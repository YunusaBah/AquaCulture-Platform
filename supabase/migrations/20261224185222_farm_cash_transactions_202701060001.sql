begin;

create table public.farm_cash_transactions (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete restrict,
 transaction_type text not null check(transaction_type in ('EXPENSE','RECEIPT','REVERSAL')),
 transaction_date date not null,
 amount numeric(14,2) not null check(amount>0),
 category text not null check(char_length(btrim(category)) between 2 and 80),
 description text not null check(char_length(btrim(description)) between 2 and 500),
 reference text check(reference is null or char_length(reference)<=160),
 linked_type text check(linked_type is null or linked_type in ('FEED_PURCHASE','DIRECT_EXPENSE','HARVEST','MARKETPLACE_ORDER')),
 linked_id uuid,
 reversal_of uuid references public.farm_cash_transactions(id) on delete restrict,
 reversed_at timestamptz,
 created_by uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 check((linked_type is null)=(linked_id is null)),
 check((transaction_type='REVERSAL')=(reversal_of is not null)),
 check(transaction_type<>'REVERSAL' or linked_id is null)
);
create index farm_cash_transactions_farm_date_idx on public.farm_cash_transactions(farm_id,transaction_date desc,id);
create unique index farm_cash_transactions_link_unique_idx on public.farm_cash_transactions(farm_id,linked_type,linked_id)
 where linked_id is not null and transaction_type<>'REVERSAL' and reversed_at is null;
create unique index farm_cash_transactions_reversal_unique_idx on public.farm_cash_transactions(reversal_of)
 where reversal_of is not null;
create function private.has_farm_cash_permission(target_farm_id uuid,permission_key text)
returns boolean language sql stable security definer set search_path=''
as $$ select auth.uid() is not null and exists(
 select 1 from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.farm_id=target_farm_id and m.user_id=auth.uid() and m.is_active and f.status='ACTIVE'
  and (m.role='OWNER' or coalesce((m.permissions->>permission_key)::boolean,false))
) $$;
revoke all on function private.has_farm_cash_permission(uuid,text) from public,anon;
grant execute on function private.has_farm_cash_permission(uuid,text) to authenticated;
alter table public.farm_cash_transactions enable row level security;
create policy farm_cash_transactions_read on public.farm_cash_transactions for select to authenticated
 using(private.has_farm_cash_permission(farm_id,'cash_transactions.read'));
create policy farm_cash_transactions_insert on public.farm_cash_transactions for insert to authenticated
 with check(private.has_farm_cash_permission(farm_id,'cash_transactions.write') and created_by=auth.uid());
revoke all on public.farm_cash_transactions from anon,authenticated;
grant select on public.farm_cash_transactions to authenticated;
grant all on public.farm_cash_transactions to service_role;

create or replace function private.valid_staff_permissions(p_permissions jsonb) returns boolean
language sql immutable set search_path=''
as $$ select coalesce(jsonb_typeof(p_permissions)='object'
 and not exists(select 1 from jsonb_each(p_permissions) e
  where e.key not in ('ponds.manage','species.read','species.write','stocking.read','stocking.write','feeding.read','feeding.write','inventory.write','water_quality.read','water_quality.write','water_quality.manage','mortality.read','mortality.write','harvest.read','harvest.write','population.read','population.manage','production_cost.write','reports.read','financial_reports.read','cash_transactions.read','cash_transactions.write')
   or jsonb_typeof(e.value)<>'boolean'),false) $$;
revoke all on function private.valid_staff_permissions(jsonb) from public,anon,authenticated;

create function public.record_farm_cash_transaction(
 p_type text,p_date date,p_amount numeric,p_category text,p_description text,p_reference text default null,
 p_linked_type text default null,p_linked_id uuid default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare fid uuid; transaction_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE'
    and private.has_farm_cash_permission(m.farm_id,'cash_transactions.write');
 if fid is null then raise exception 'Cash transaction write permission required' using errcode='42501'; end if;
 if p_type is null or p_type not in ('EXPENSE','RECEIPT') or p_date is null or p_amount is null or p_amount<=0
  or char_length(btrim(coalesce(p_category,''))) not between 2 and 80
  or char_length(btrim(coalesce(p_description,''))) not between 2 and 500
  or p_reference is not null and char_length(p_reference)>160
  or (p_linked_type is null)<>(p_linked_id is null) then raise exception 'Invalid cash transaction' using errcode='22023'; end if;
 if p_linked_type is not null then
  if p_type='EXPENSE' and p_linked_type='FEED_PURCHASE' and exists(select 1 from public.feed_purchase_lots where id=p_linked_id and farm_id=fid) then null;
  elsif p_type='EXPENSE' and p_linked_type='DIRECT_EXPENSE' and exists(select 1 from public.production_cost_ledger where id=p_linked_id and farm_id=fid and entry_type='DIRECT_EXPENSE') then null;
  elsif p_type='RECEIPT' and p_linked_type='HARVEST' and exists(select 1 from public.harvest_events where id=p_linked_id and farm_id=fid) then null;
  elsif p_type='RECEIPT' and p_linked_type='MARKETPLACE_ORDER' and exists(select 1 from public.marketplace_orders where id=p_linked_id and farm_id=fid) then null;
  else raise exception 'Linked farm record not found or not valid for this transaction' using errcode='P0002'; end if;
 end if;
 insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,linked_type,linked_id,created_by)
 values(fid,p_type,p_date,p_amount,btrim(p_category),btrim(p_description),nullif(btrim(p_reference),''),p_linked_type,p_linked_id,auth.uid()) returning id into transaction_id;
 return transaction_id;
end $$;

create function public.reverse_farm_cash_transaction(p_transaction_id uuid,p_reason text,p_date date default current_date)
returns uuid language plpgsql security definer set search_path=''
as $$
declare fid uuid; original public.farm_cash_transactions%rowtype; reversal_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE'
    and private.has_farm_cash_permission(m.farm_id,'cash_transactions.write');
 if fid is null then raise exception 'Cash transaction write permission required' using errcode='42501'; end if;
 if p_reason is null or char_length(btrim(p_reason)) not between 3 and 500 or p_date is null then raise exception 'A reason and valid reversal date are required' using errcode='22023'; end if;
 select * into original from public.farm_cash_transactions where id=p_transaction_id and farm_id=fid for update;
 if not found or original.transaction_type='REVERSAL' then raise exception 'Cash transaction not found' using errcode='P0002'; end if;
 if exists(select 1 from public.farm_cash_transactions where reversal_of=original.id) then raise exception 'This transaction has already been reversed' using errcode='23505'; end if;
 update public.farm_cash_transactions set reversed_at=now() where id=original.id;
 insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,reversal_of,created_by)
 values(fid,'REVERSAL',p_date,original.amount,original.category,btrim(p_reason),original.reference,original.id,auth.uid()) returning id into reversal_id;
 return reversal_id;
end $$;
create function public.get_farm_cash_summary(p_from date default null,p_to date default null)
returns table(cash_spent numeric,cash_received numeric,net_cash_movement numeric)
language plpgsql stable security definer set search_path=''
as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
  where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE'
    and private.has_farm_cash_permission(m.farm_id,'cash_transactions.read');
 if fid is null then raise exception 'Cash transaction read permission required' using errcode='42501'; end if;
 if p_from is not null and p_to is not null and p_from>p_to then raise exception 'Invalid cash date range' using errcode='22023'; end if;
 return query select
  coalesce(sum(case when t.transaction_type='EXPENSE' then t.amount when t.transaction_type='REVERSAL' and original.transaction_type='EXPENSE' then -t.amount else 0 end),0),
  coalesce(sum(case when t.transaction_type='RECEIPT' then t.amount when t.transaction_type='REVERSAL' and original.transaction_type='RECEIPT' then -t.amount else 0 end),0),
  coalesce(sum(case when t.transaction_type='RECEIPT' then t.amount when t.transaction_type='EXPENSE' then -t.amount when t.transaction_type='REVERSAL' and original.transaction_type='EXPENSE' then t.amount when t.transaction_type='REVERSAL' and original.transaction_type='RECEIPT' then -t.amount else 0 end),0)
 from public.farm_cash_transactions t left join public.farm_cash_transactions original on original.id=t.reversal_of
 where t.farm_id=fid and (p_from is null or t.transaction_date>=p_from) and (p_to is null or t.transaction_date<=p_to);
end $$;
revoke all on function public.record_farm_cash_transaction(text,date,numeric,text,text,text,text,uuid) from public,anon;
grant execute on function public.record_farm_cash_transaction(text,date,numeric,text,text,text,text,uuid) to authenticated;
revoke all on function public.reverse_farm_cash_transaction(uuid,text,date) from public,anon;
grant execute on function public.reverse_farm_cash_transaction(uuid,text,date) to authenticated;
revoke all on function public.get_farm_cash_summary(date,date) from public,anon;
grant execute on function public.get_farm_cash_summary(date,date) to authenticated;
commit;
