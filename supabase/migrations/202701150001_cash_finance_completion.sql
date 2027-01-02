begin;

alter table public.farm_inventory_purchases
 add column if not exists supplier_name text not null default 'Unspecified supplier'
 check(char_length(trim(supplier_name)) between 1 and 160);

alter table public.farm_cash_transactions drop constraint if exists farm_cash_transactions_linked_type_check;
alter table public.farm_cash_transactions add constraint farm_cash_transactions_linked_type_check
 check(linked_type is null or linked_type in (
  'FEED_PURCHASE','DIRECT_EXPENSE','HARVEST','MARKETPLACE_ORDER','ASSET_ACQUISITION',
  'SALE_PAYMENT','EQUIPMENT_MAINTENANCE','INVENTORY_PURCHASE_PAYMENT','FINANCE_PAYABLE_PAYMENT'
 ));

create table public.farm_cash_opening_balances (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null unique references public.farms(id) on delete restrict,
 opening_balance numeric(16,2) not null check(opening_balance>=0 and opening_balance<=999999999999.99),
 effective_date date not null,
 notes text not null default '' check(char_length(notes)<=1000),
 updated_by uuid not null references auth.users(id) on delete restrict,
 updated_at timestamptz not null default now()
);
create table public.farm_cash_opening_balance_revisions (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete restrict,
 before_state jsonb,
 after_state jsonb not null,
 reason text not null check(char_length(trim(reason)) between 3 and 500),
 actor_user_id uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now()
);
create table public.farm_finance_payables (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete restrict,
 payable_type text not null check(payable_type in ('SUPPLIER','PAYROLL','OTHER')),
 source_type text not null default 'MANUAL' check(source_type in ('MANUAL','INVENTORY_PURCHASE')),
 source_id uuid,
 payee text not null check(char_length(trim(payee)) between 1 and 160),
 description text not null check(char_length(trim(description)) between 2 and 500),
 total_amount numeric(16,2) not null check(total_amount>0 and total_amount<=999999999999.99),
 due_date date,
 notes text not null default '' check(char_length(notes)<=2000),
 idempotency_key uuid not null,
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(),
 unique(farm_id,idempotency_key),
 check((source_type='MANUAL' and source_id is null) or (source_type='INVENTORY_PURCHASE' and source_id is not null))
);
create unique index farm_finance_payables_source_uidx on public.farm_finance_payables(farm_id,source_type,source_id) where source_id is not null;
create index farm_finance_payables_farm_due_idx on public.farm_finance_payables(farm_id,due_date,created_at desc);

create table public.farm_finance_payable_payments (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete restrict,
 payable_id uuid not null references public.farm_finance_payables(id) on delete restrict,
 amount numeric(16,2) not null check(amount>0),
 paid_at date not null,
 payment_method text not null check(payment_method in ('Cash','Bank Transfer','Mobile Money','Other')),
 reference text,
 notes text not null default '' check(char_length(notes)<=2000),
 cash_transaction_id uuid unique references public.farm_cash_transactions(id) on delete restrict,
 idempotency_key uuid not null,
 reversed_at timestamptz,
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(),
 unique(farm_id,idempotency_key)
);
create index farm_finance_payable_payments_payable_idx on public.farm_finance_payable_payments(payable_id,paid_at desc);

alter table public.farm_cash_opening_balances enable row level security;
alter table public.farm_cash_opening_balance_revisions enable row level security;
alter table public.farm_finance_payables enable row level security;
alter table public.farm_finance_payable_payments enable row level security;
create policy farm_cash_opening_read on public.farm_cash_opening_balances for select to authenticated
 using(private.has_farm_cash_permission(farm_id,'cash_transactions.read'));
create policy farm_cash_opening_revisions_read on public.farm_cash_opening_balance_revisions for select to authenticated
 using(private.has_farm_cash_permission(farm_id,'cash_transactions.read'));
create policy farm_finance_payables_read on public.farm_finance_payables for select to authenticated
 using(private.has_farm_cash_permission(farm_id,'cash_transactions.read'));
create policy farm_finance_payable_payments_read on public.farm_finance_payable_payments for select to authenticated
 using(private.has_farm_cash_permission(farm_id,'cash_transactions.read'));
revoke all on public.farm_cash_opening_balances,public.farm_cash_opening_balance_revisions,
 public.farm_finance_payables,public.farm_finance_payable_payments from anon,authenticated;
grant select on public.farm_cash_opening_balances,public.farm_cash_opening_balance_revisions,
 public.farm_finance_payables,public.farm_finance_payable_payments to authenticated;

create function public.purchase_farm_inventory_with_supplier(
 p_item_id uuid,p_quantity numeric,p_unit text,p_unit_cost numeric,p_purchase_date timestamptz,
 p_notes text,p_idempotency_key uuid,p_supplier_name text default 'Unspecified supplier'
) returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; purchase_id uuid; purchase_row public.farm_inventory_purchases%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'inventory.write') then raise exception 'Inventory write permission required' using errcode='42501';end if;
 if char_length(trim(coalesce(p_supplier_name,''))) not between 1 and 160 then raise exception 'Supplier name is required' using errcode='22023';end if;
 purchase_id:=public.purchase_farm_inventory(p_item_id,p_quantity,p_unit,p_unit_cost,p_purchase_date,p_notes,p_idempotency_key);
 select * into purchase_row from public.farm_inventory_purchases where id=purchase_id and farm_id=fid for update;
 if not found then raise exception 'Inventory purchase not found' using errcode='P0002';end if;
 update public.farm_inventory_purchases set supplier_name=trim(p_supplier_name) where id=purchase_id and farm_id=fid;
 if purchase_row.total_cost>0 then
  insert into public.farm_finance_payables(farm_id,payable_type,source_type,source_id,payee,description,total_amount,notes,idempotency_key,created_by)
  values(fid,'SUPPLIER','INVENTORY_PURCHASE',purchase_id,trim(p_supplier_name),
   'Inventory purchase: '||(select i.item_name from public.farm_inventory_items i where i.id=purchase_row.item_id and i.farm_id=fid),
   purchase_row.total_cost,coalesce(purchase_row.notes,''),p_idempotency_key,auth.uid())
  on conflict(farm_id,source_type,source_id) where source_id is not null do update
   set payee=excluded.payee,description=excluded.description
   where farm_finance_payables.total_amount=excluded.total_amount;
 end if;
 return purchase_id;
end $$;
revoke all on function public.purchase_farm_inventory_with_supplier(uuid,numeric,text,numeric,timestamptz,text,uuid,text) from public,anon;
grant execute on function public.purchase_farm_inventory_with_supplier(uuid,numeric,text,numeric,timestamptz,text,uuid,text) to authenticated;

create function public.set_aqua_cash_opening_balance(p_amount numeric,p_effective_date date,p_notes text,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; row_id uuid; before_state jsonb; after_state jsonb;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_cash_permission(fid,'cash_transactions.write') then raise exception 'Cash write permission required' using errcode='42501';end if;
 if p_amount is null or p_amount<0 or p_amount>999999999999.99 or p_effective_date is null or p_effective_date>current_date
  or char_length(coalesce(p_notes,''))>1000 or char_length(trim(coalesce(p_reason,''))) not between 3 and 500 then
  raise exception 'Invalid opening balance details' using errcode='22023';
 end if;
 select id,to_jsonb(b) into row_id,before_state from public.farm_cash_opening_balances b where farm_id=fid for update;
 if row_id is null then
  insert into public.farm_cash_opening_balances(farm_id,opening_balance,effective_date,notes,updated_by)
  values(fid,p_amount,p_effective_date,coalesce(trim(p_notes),''),auth.uid()) returning id into row_id;
 else
  update public.farm_cash_opening_balances set opening_balance=p_amount,effective_date=p_effective_date,notes=coalesce(trim(p_notes),''),updated_by=auth.uid(),updated_at=now()
  where id=row_id;
 end if;
 select to_jsonb(b) into after_state from public.farm_cash_opening_balances b where id=row_id;
 insert into public.farm_cash_opening_balance_revisions(farm_id,before_state,after_state,reason,actor_user_id)
 values(fid,before_state,after_state,trim(p_reason),auth.uid());
 return row_id;
end $$;
revoke all on function public.set_aqua_cash_opening_balance(numeric,date,text,text) from public,anon;
grant execute on function public.set_aqua_cash_opening_balance(numeric,date,text,text) to authenticated;

create function public.get_aqua_cash_position()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid; opening public.farm_cash_opening_balances%rowtype; received numeric; spent numeric; net numeric;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_cash_permission(fid,'cash_transactions.read') then raise exception 'Cash read permission required' using errcode='42501';end if;
 select * into opening from public.farm_cash_opening_balances where farm_id=fid;
 select coalesce(sum(case when t.transaction_type='RECEIPT' then t.amount when t.transaction_type='REVERSAL' and original.transaction_type='RECEIPT' then -t.amount else 0 end),0),
        coalesce(sum(case when t.transaction_type='EXPENSE' then t.amount when t.transaction_type='REVERSAL' and original.transaction_type='EXPENSE' then -t.amount else 0 end),0)
 into received,spent
 from public.farm_cash_transactions t left join public.farm_cash_transactions original on original.id=t.reversal_of
 where t.farm_id=fid and (opening.id is null or t.transaction_date>=opening.effective_date);
 net:=received-spent;
 return jsonb_build_object('openingConfigured',opening.id is not null,'openingBalance',coalesce(opening.opening_balance,0),
  'effectiveDate',opening.effective_date,'notes',coalesce(opening.notes,''),'cashReceived',received,'cashSpent',spent,
  'netCashMovement',net,'availableCash',coalesce(opening.opening_balance,0)+net);
end $$;
revoke all on function public.get_aqua_cash_position() from public,anon;
grant execute on function public.get_aqua_cash_position() to authenticated;

create function public.create_aqua_finance_payable(p_type text,p_payee text,p_description text,p_amount numeric,p_due_date date,p_notes text,p_idempotency_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; payable_id uuid; existing public.farm_finance_payables%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_cash_permission(fid,'cash_transactions.write') then raise exception 'Finance write permission required' using errcode='42501';end if;
 if p_type is null or p_type not in ('SUPPLIER','PAYROLL','OTHER') or char_length(trim(coalesce(p_payee,''))) not between 1 and 160
  or char_length(trim(coalesce(p_description,''))) not between 2 and 500 or p_amount is null or p_amount<=0 or p_amount>999999999999.99
  or p_due_date>current_date+interval '20 years' or char_length(coalesce(p_notes,''))>2000 or p_idempotency_key is null then
  raise exception 'Invalid payable details' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_idempotency_key::text,0));
 select * into existing from public.farm_finance_payables where farm_id=fid and idempotency_key=p_idempotency_key;
 if found then return existing.id;end if;
 insert into public.farm_finance_payables(farm_id,payable_type,payee,description,total_amount,due_date,notes,idempotency_key,created_by)
 values(fid,p_type,trim(p_payee),trim(p_description),p_amount,p_due_date,nullif(trim(p_notes),''),p_idempotency_key,auth.uid()) returning id into payable_id;
 return payable_id;
end $$;
revoke all on function public.create_aqua_finance_payable(text,text,text,numeric,date,text,uuid) from public,anon;
grant execute on function public.create_aqua_finance_payable(text,text,text,numeric,date,text,uuid) to authenticated;

create function public.record_aqua_finance_payable_payment(p_payable_id uuid,p_amount numeric,p_paid_at date,p_method text,p_reference text,p_notes text,p_idempotency_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; payable public.farm_finance_payables%rowtype; payment_id uuid; cash_id uuid; paid numeric; existing public.farm_finance_payable_payments%rowtype;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_cash_permission(fid,'cash_transactions.write') then raise exception 'Finance write permission required' using errcode='42501';end if;
 if p_amount is null or p_amount<=0 or p_paid_at is null or p_paid_at>current_date or p_method is null or p_method not in ('Cash','Bank Transfer','Mobile Money','Other')
  or char_length(coalesce(p_reference,''))>160 or char_length(coalesce(p_notes,''))>2000 or p_idempotency_key is null then
  raise exception 'Invalid payable payment details' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_idempotency_key::text,0));
 select * into existing from public.farm_finance_payable_payments where farm_id=fid and idempotency_key=p_idempotency_key;
 if found then return existing.cash_transaction_id;end if;
 select * into payable from public.farm_finance_payables where id=p_payable_id and farm_id=fid for update;
 if not found then raise exception 'Payable not found' using errcode='P0002';end if;
 select coalesce(sum(amount),0) into paid from public.farm_finance_payable_payments where payable_id=payable.id and farm_id=fid and reversed_at is null;
 if p_amount>payable.total_amount-paid then raise exception 'Payment exceeds the outstanding payable balance' using errcode='23514';end if;
 insert into public.farm_finance_payable_payments(farm_id,payable_id,amount,paid_at,payment_method,reference,notes,idempotency_key,created_by)
 values(fid,payable.id,p_amount,p_paid_at,p_method,nullif(trim(p_reference),''),coalesce(trim(p_notes),''),p_idempotency_key,auth.uid()) returning id into payment_id;
 insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,linked_type,linked_id,created_by)
 values(fid,'EXPENSE',p_paid_at,p_amount,case payable.payable_type when 'PAYROLL' then 'Payroll' when 'SUPPLIER' then 'Supplier payment' else 'Other payable' end,
  'Payment to '||payable.payee||': '||payable.description,nullif(trim(p_reference),''),'FINANCE_PAYABLE_PAYMENT',payment_id,auth.uid())
 returning id into cash_id;
 update public.farm_finance_payable_payments set cash_transaction_id=cash_id where id=payment_id;
 return cash_id;
end $$;
revoke all on function public.record_aqua_finance_payable_payment(uuid,numeric,date,text,text,text,uuid) from public,anon;
grant execute on function public.record_aqua_finance_payable_payment(uuid,numeric,date,text,text,text,uuid) to authenticated;

create function public.reverse_aqua_finance_payable_payment(p_payment_id uuid,p_reason text,p_date date)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; payment public.farm_finance_payable_payments%rowtype; original public.farm_cash_transactions%rowtype; reversal_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_cash_permission(fid,'cash_transactions.write') then raise exception 'Finance write permission required' using errcode='42501';end if;
 if char_length(trim(coalesce(p_reason,''))) not between 3 and 500 or p_date is null or p_date>current_date then raise exception 'A reason and valid reversal date are required' using errcode='22023';end if;
 select * into payment from public.farm_finance_payable_payments where id=p_payment_id and farm_id=fid for update;
 if not found or payment.reversed_at is not null then raise exception 'Payable payment not found or already reversed' using errcode='P0002';end if;
 select * into original from public.farm_cash_transactions where id=payment.cash_transaction_id and farm_id=fid for update;
 if not found or original.reversed_at is not null then raise exception 'Linked cash payment cannot be reversed' using errcode='23514';end if;
 update public.farm_cash_transactions set reversed_at=now() where id=original.id;
 insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,reversal_of,created_by)
 values(fid,'REVERSAL',p_date,original.amount,original.category,trim(p_reason),original.reference,original.id,auth.uid()) returning id into reversal_id;
 update public.farm_finance_payable_payments set reversed_at=now() where id=payment.id;
 return reversal_id;
end $$;
revoke all on function public.reverse_aqua_finance_payable_payment(uuid,text,date) from public,anon;
grant execute on function public.reverse_aqua_finance_payable_payment(uuid,text,date) to authenticated;

create or replace function public.get_aqua_finance_obligations()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_cash_permission(fid,'cash_transactions.read') or private.has_farm_permission(fid,'financial_reports.read')) then raise exception 'Finance read permission required' using errcode='42501';end if;
 return jsonb_build_object(
  'receivables',coalesce((select jsonb_agg(jsonb_build_object('sale_id',s.id,'sale_number',s.sale_number,'sale_date',s.sold_at,'customer',coalesce(c.name,'Walk-in customer'),'total_amount',s.total_amount,'amount_paid',s.paid_amount,'balance',s.total_amount-s.paid_amount,'payment_status',s.payment_status) order by s.sold_at desc) from public.farm_sales s left join public.farm_customers c on c.id=s.customer_id and c.farm_id=s.farm_id where s.farm_id=fid and s.status='OPEN' and s.total_amount>s.paid_amount),'[]'::jsonb),
  'payables',coalesce((select jsonb_agg(to_jsonb(x) order by x.recorded_at desc) from (
   select m.id as maintenance_id,null::uuid as payable_id,'EQUIPMENT_MAINTENANCE'::text as source_type,
    'SUPPLIER'::text as payable_type,e.equipment_name as payee,e.equipment_name as equipment,m.description,
    m.cost as amount_owed,0::numeric as amount_paid,m.cost as balance,m.next_maintenance_at as due_date,
    m.payment_status,m.maintained_at as recorded_at
   from public.equipment_maintenance_records m join public.farm_equipment e on e.id=m.equipment_id and e.farm_id=m.farm_id
   where m.farm_id=fid and m.payment_status='UNPAID' and m.cost>0
   union all
   select null::uuid,p.id,p.source_type,p.payable_type,p.payee,null::text,p.description,p.total_amount,
    coalesce(sum(pay.amount) filter(where pay.reversed_at is null),0),
    p.total_amount-coalesce(sum(pay.amount) filter(where pay.reversed_at is null),0),
    p.due_date,case when p.total_amount<=coalesce(sum(pay.amount) filter(where pay.reversed_at is null),0) then 'PAID'
     when coalesce(sum(pay.amount) filter(where pay.reversed_at is null),0)>0 then 'PARTIAL' else 'UNPAID' end,p.created_at
   from public.farm_finance_payables p left join public.farm_finance_payable_payments pay on pay.payable_id=p.id
   where p.farm_id=fid group by p.id
   having p.total_amount>coalesce(sum(pay.amount) filter(where pay.reversed_at is null),0)
  ) x),'[]'::jsonb)
 );
end $$;
revoke all on function public.get_aqua_finance_obligations() from public,anon;
grant execute on function public.get_aqua_finance_obligations() to authenticated;

create function public.get_aqua_finance_period_report(p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid; result jsonb;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_cash_permission(fid,'cash_transactions.read') or private.has_farm_permission(fid,'financial_reports.read')) then raise exception 'Finance read permission required' using errcode='42501';end if;
 if p_from is null or p_to is null or p_from>p_to then raise exception 'Choose a valid report period' using errcode='22023';end if;
 select jsonb_build_object(
  'totals',jsonb_build_object(
   'cashReceived',coalesce(sum(case when t.transaction_type='RECEIPT' then t.amount when t.transaction_type='REVERSAL' and original.transaction_type='RECEIPT' then -t.amount else 0 end),0),
   'cashSpent',coalesce(sum(case when t.transaction_type='EXPENSE' then t.amount when t.transaction_type='REVERSAL' and original.transaction_type='EXPENSE' then -t.amount else 0 end),0),
   'netCashMovement',coalesce(sum(case when t.transaction_type='RECEIPT' then t.amount when t.transaction_type='EXPENSE' then -t.amount when t.transaction_type='REVERSAL' and original.transaction_type='EXPENSE' then t.amount when t.transaction_type='REVERSAL' and original.transaction_type='RECEIPT' then -t.amount else 0 end),0)
  ),
  'byMonth',coalesce((select jsonb_agg(jsonb_build_object('period',period,'cashReceived',cash_received,'cashSpent',cash_spent,'netCashMovement',cash_received-cash_spent) order by period) from (
   select to_char(t.transaction_date,'YYYY-MM') period,
    sum(case when t.transaction_type='RECEIPT' then t.amount when t.transaction_type='REVERSAL' and o.transaction_type='RECEIPT' then -t.amount else 0 end) cash_received,
    sum(case when t.transaction_type='EXPENSE' then t.amount when t.transaction_type='REVERSAL' and o.transaction_type='EXPENSE' then -t.amount else 0 end) cash_spent
   from public.farm_cash_transactions t left join public.farm_cash_transactions o on o.id=t.reversal_of
   where t.farm_id=fid and t.transaction_date between p_from and p_to group by 1
  ) m),'[]'::jsonb),
  'byCategory',coalesce((select jsonb_agg(jsonb_build_object('category',category,'cashReceived',cash_received,'cashSpent',cash_spent,'netCashMovement',cash_received-cash_spent) order by category) from (
   select t.category,
    sum(case when t.transaction_type='RECEIPT' then t.amount when t.transaction_type='REVERSAL' and o.transaction_type='RECEIPT' then -t.amount else 0 end) cash_received,
    sum(case when t.transaction_type='EXPENSE' then t.amount when t.transaction_type='REVERSAL' and o.transaction_type='EXPENSE' then -t.amount else 0 end) cash_spent
   from public.farm_cash_transactions t left join public.farm_cash_transactions o on o.id=t.reversal_of
   where t.farm_id=fid and t.transaction_date between p_from and p_to group by t.category
  ) c),'[]'::jsonb)
 ) into result from public.farm_cash_transactions t left join public.farm_cash_transactions original on original.id=t.reversal_of
 where t.farm_id=fid and t.transaction_date between p_from and p_to;
 return coalesce(result,jsonb_build_object('totals',jsonb_build_object('cashReceived',0,'cashSpent',0,'netCashMovement',0),'byMonth','[]'::jsonb,'byCategory','[]'::jsonb));
end $$;
revoke all on function public.get_aqua_finance_period_report(date,date) from public,anon;
grant execute on function public.get_aqua_finance_period_report(date,date) to authenticated;

notify pgrst,'reload schema';
commit;
