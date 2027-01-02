begin;

-- Keep the existing atomic transfer engine and add submission/reversal audit.
alter table public.fish_transfers
 add column if not exists reversed_at timestamptz,
 add column if not exists reversal_reason text;
alter table public.fish_transfers add constraint fish_transfers_reversal_pair_check
 check ((reversed_at is null)=(reversal_reason is null));

create table public.fish_transfer_requests (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete restrict,
 idempotency_key uuid not null,
 transfer_id uuid not null references public.fish_transfers(id) on delete restrict,
 created_at timestamptz not null default now(),
 unique(farm_id,idempotency_key), unique(transfer_id)
);
create table public.fish_transfer_reversals (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete restrict,
 transfer_id uuid not null unique references public.fish_transfers(id) on delete restrict,
 reason text not null check(char_length(trim(reason)) between 3 and 500),
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);
create table public.fish_transfer_revisions (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete restrict,
 transfer_id uuid not null references public.fish_transfers(id) on delete restrict,
 before_state jsonb not null,after_state jsonb not null,
 actor_user_id uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now()
);

-- Paid maintenance generates one actual cash outflow; cost allocation remains
-- in the existing production cost ledger and is never counted as cash twice.
alter table public.farm_cash_transactions drop constraint if exists farm_cash_transactions_linked_type_check;
alter table public.farm_cash_transactions add constraint farm_cash_transactions_linked_type_check
 check(linked_type is null or linked_type in ('FEED_PURCHASE','DIRECT_EXPENSE','HARVEST','MARKETPLACE_ORDER','ASSET_ACQUISITION','SALE_PAYMENT','EQUIPMENT_MAINTENANCE'));
alter table public.fish_transfer_requests enable row level security;
alter table public.fish_transfer_reversals enable row level security;
alter table public.fish_transfer_revisions enable row level security;
create policy fish_transfer_requests_read on public.fish_transfer_requests for select to authenticated
 using(private.has_farm_permission(farm_id,'stocking.read') or private.has_farm_permission(farm_id,'population.read'));
create policy fish_transfer_reversals_read on public.fish_transfer_reversals for select to authenticated
 using(private.has_farm_permission(farm_id,'stocking.read') or private.has_farm_permission(farm_id,'population.read'));
create policy fish_transfer_revisions_read on public.fish_transfer_revisions for select to authenticated
 using(private.has_farm_permission(farm_id,'stocking.read') or private.has_farm_permission(farm_id,'population.read'));
revoke all on public.fish_transfer_requests,public.fish_transfer_reversals,public.fish_transfer_revisions from anon,authenticated;
grant select on public.fish_transfer_requests,public.fish_transfer_reversals,public.fish_transfer_revisions to authenticated;

create or replace function public.record_fish_transfer_idempotent(
 p_source_pond_id uuid,p_source_batch_id uuid,p_destination_pond_id uuid,
 p_quantity_sent integer,p_transport_losses integer,p_transferred_at timestamptz,
 p_reason text,p_observations text,p_idempotency_key uuid
) returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; transfer_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'stocking.write') then raise exception 'Not authorized' using errcode='42501';end if;
 if p_idempotency_key is null then raise exception 'Transfer request key is required' using errcode='22023';end if;
 perform pg_advisory_xact_lock(hashtextextended(fid::text||p_idempotency_key::text,0));
 select r.transfer_id into transfer_id from public.fish_transfer_requests r where r.farm_id=fid and r.idempotency_key=p_idempotency_key;
 if found then return transfer_id;end if;
 transfer_id:=public.record_fish_transfer(p_source_pond_id,p_source_batch_id,p_destination_pond_id,p_quantity_sent,p_transport_losses,p_transferred_at,p_reason,p_observations);
 insert into public.fish_transfer_requests(farm_id,idempotency_key,transfer_id) values(fid,p_idempotency_key,transfer_id);
 return transfer_id;
end $$;
revoke all on function public.record_fish_transfer_idempotent(uuid,uuid,uuid,integer,integer,timestamptz,text,text,uuid) from public,anon;
grant execute on function public.record_fish_transfer_idempotent(uuid,uuid,uuid,integer,integer,timestamptz,text,text,uuid) to authenticated;

alter table public.operational_population_movements drop constraint if exists operational_population_movements_movement_type_check;
alter table public.operational_population_movements add constraint operational_population_movements_movement_type_check
 check(movement_type in ('STOCKING','MORTALITY','HARVEST','ADJUSTMENT','TRANSFER_OUT','TRANSFER_IN','TRANSFER_REVERSE_OUT','TRANSFER_REVERSE_IN'));

create or replace function private.sync_costing_population_adjustment()
returns trigger language plpgsql security definer set search_path='' as $$
declare batch_id uuid; left_count integer; take_count integer; cohort_id uuid; b record; reversal public.fish_transfer_reversals%rowtype; transfer_row public.fish_transfers%rowtype;
begin
 if new.movement_type='STOCKING' then
  select id into batch_id from public.production_batches where stocking_event_id=new.source_id and farm_id=new.farm_id;
  if batch_id is not null then insert into public.production_population_allocations values(new.id,batch_id,new.quantity_delta,'STOCKING_SOURCE') on conflict do nothing;end if;
 elsif new.movement_type='ADJUSTMENT' then
  left_count:=abs(new.quantity_delta);
  if new.quantity_delta>0 then
   select id into cohort_id from public.production_batches where farm_id=new.farm_id and pond_id=new.pond_id and species_id=new.species_id order by stocked_at,id limit 1;
   if cohort_id is null then raise exception 'No batch for population adjustment' using errcode='23514';end if;
   update public.production_batches set live_quantity=live_quantity+left_count,cost_complete=false,is_closed=false where id=cohort_id;
   insert into public.production_population_allocations values(new.id,cohort_id,left_count,'UNRESOLVED_ADJUSTMENT');
  else
   for b in select id,live_quantity from public.production_batches where farm_id=new.farm_id and pond_id=new.pond_id and species_id=new.species_id and live_quantity>0 order by stocked_at,id for update loop
    exit when left_count=0;take_count:=least(left_count,b.live_quantity);
    update public.production_batches set live_quantity=live_quantity-take_count,cost_complete=false,is_closed=(live_quantity-take_count=0) where id=b.id;
    insert into public.production_population_allocations values(new.id,b.id,-take_count,'UNRESOLVED_ADJUSTMENT');left_count:=left_count-take_count;
   end loop;
   if left_count>0 then raise exception 'Adjustment exceeds batch population' using errcode='23514';end if;
  end if;
 elsif new.movement_type in ('TRANSFER_OUT','TRANSFER_IN') then
  select * into transfer_row from public.fish_transfers where id=new.source_id and farm_id=new.farm_id;
  if not found then raise exception 'Transfer reference not found' using errcode='23503';end if;
  batch_id:=case when new.movement_type='TRANSFER_OUT' then transfer_row.source_batch_id else transfer_row.destination_batch_id end;
  insert into public.production_population_allocations(movement_id,batch_id,quantity_delta,allocation_method)
  values(new.id,batch_id,new.quantity_delta,case when new.movement_type='TRANSFER_OUT' then 'TRANSFER_SOURCE' else 'TRANSFER_DESTINATION' end);
 elsif new.movement_type in ('TRANSFER_REVERSE_OUT','TRANSFER_REVERSE_IN') then
  select * into reversal from public.fish_transfer_reversals where id=new.source_id and farm_id=new.farm_id;
  if not found then raise exception 'Transfer reversal reference not found' using errcode='23503';end if;
  select * into transfer_row from public.fish_transfers where id=reversal.transfer_id and farm_id=new.farm_id;
  batch_id:=case when new.movement_type='TRANSFER_REVERSE_OUT' then transfer_row.destination_batch_id else transfer_row.source_batch_id end;
  insert into public.production_population_allocations(movement_id,batch_id,quantity_delta,allocation_method)
  values(new.id,batch_id,new.quantity_delta,case when new.movement_type='TRANSFER_REVERSE_OUT' then 'TRANSFER_SOURCE' else 'TRANSFER_DESTINATION' end);
 end if;
 return new;
end $$;

create or replace function public.reverse_fish_transfer(p_transfer_id uuid,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; transfer_row public.fish_transfers%rowtype; source_batch public.production_batches%rowtype;
 destination_batch public.production_batches%rowtype; reversal_id uuid; source_capacity numeric; source_population bigint;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'stocking.write') then raise exception 'Not authorized' using errcode='42501';end if;
 if p_transfer_id is null or char_length(trim(coalesce(p_reason,''))) not between 3 and 500 then raise exception 'A transfer and reversal reason are required' using errcode='22023';end if;
 select * into transfer_row from public.fish_transfers where id=p_transfer_id and farm_id=fid for update;
 if not found then raise exception 'Transfer not found' using errcode='P0002';end if;
 select id into reversal_id from public.fish_transfer_reversals where transfer_id=transfer_row.id;
 if found then return reversal_id;end if;
 perform 1 from public.ponds where id=least(transfer_row.source_pond_id,transfer_row.destination_pond_id) and farm_id=fid for update;
 perform 1 from public.ponds where id=greatest(transfer_row.source_pond_id,transfer_row.destination_pond_id) and farm_id=fid for update;
 select * into source_batch from public.production_batches where id=transfer_row.source_batch_id and farm_id=fid for update;
 select * into destination_batch from public.production_batches where id=transfer_row.destination_batch_id and farm_id=fid for update;
 if source_batch.id is null or destination_batch.id is null then raise exception 'Transfer cohorts are unavailable' using errcode='23514';end if;
 if destination_batch.live_quantity<transfer_row.quantity_received or destination_batch.remaining_cost<transfer_row.transfer_cost then
  raise exception 'The destination cohort has already consumed or moved part of this transfer; reverse its later activity first' using errcode='23514';
 end if;
 select capacity into source_capacity from public.ponds where id=transfer_row.source_pond_id and farm_id=fid;
 select coalesce(sum(live_quantity),0) into source_population from public.production_batches where farm_id=fid and pond_id=transfer_row.source_pond_id and not is_closed;
 if source_capacity is not null and source_population+transfer_row.quantity_sent>source_capacity then raise exception 'Reversal would exceed source pond capacity' using errcode='23514';end if;
 insert into public.fish_transfer_reversals(farm_id,transfer_id,reason,created_by) values(fid,transfer_row.id,trim(p_reason),auth.uid()) returning id into reversal_id;
 update public.production_batches set live_quantity=live_quantity+transfer_row.quantity_sent,
  remaining_cost=remaining_cost+transfer_row.source_cost_removed,
  mortality_quantity=greatest(0,mortality_quantity-transfer_row.transport_losses),is_closed=false
 where id=source_batch.id;
 update public.production_batches set live_quantity=live_quantity-transfer_row.quantity_received,
  remaining_cost=remaining_cost-transfer_row.transfer_cost,is_closed=(live_quantity-transfer_row.quantity_received=0)
 where id=destination_batch.id;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,note,actor_user_id)
 values(fid,transfer_row.destination_pond_id,transfer_row.species_id,'TRANSFER_REVERSE_OUT',-transfer_row.quantity_received,reversal_id,'Reversal of fish transfer '||transfer_row.id::text,auth.uid()),
 (fid,transfer_row.source_pond_id,transfer_row.species_id,'TRANSFER_REVERSE_IN',transfer_row.quantity_sent,reversal_id,'Reversal of fish transfer '||transfer_row.id::text,auth.uid());
 insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id,occurred_at)
 values(fid,source_batch.id,'TRANSFER_IN',transfer_row.source_cost_removed,transfer_row.quantity_sent,'fish_transfer_reversals',reversal_id,'Restored source cost on transfer reversal',auth.uid(),now()),
 (fid,destination_batch.id,'TRANSFER_OUT',transfer_row.transfer_cost,transfer_row.quantity_received,'fish_transfer_reversals',reversal_id,'Removed carried cost on transfer reversal',auth.uid(),now())
 on conflict(batch_id,entry_type,source_type,source_id) do nothing;
 update public.fish_transfers set reversed_at=now(),reversal_reason=trim(p_reason) where id=transfer_row.id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(fid,auth.uid(),'FISH_TRANSFER_REVERSED','fish_transfers',transfer_row.id,jsonb_build_object('reversal_id',reversal_id,'reason',trim(p_reason),'source_cost_restored',transfer_row.source_cost_removed,'destination_cost_removed',transfer_row.transfer_cost));
 return reversal_id;
end $$;
revoke all on function public.reverse_fish_transfer(uuid,text) from public,anon;
grant execute on function public.reverse_fish_transfer(uuid,text) to authenticated;

create function public.update_fish_transfer_details(p_transfer_id uuid,p_transferred_at timestamptz,p_reason text,p_observations text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; transfer_row public.fish_transfers%rowtype; revision_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'stocking.write') then raise exception 'Not authorized' using errcode='42501';end if;
 if p_transfer_id is null or p_transferred_at is null or nullif(trim(coalesce(p_reason,'')),'') is null or char_length(trim(p_reason))>80 or char_length(coalesce(p_observations,''))>2000 then raise exception 'Invalid transfer details' using errcode='22023';end if;
 select * into transfer_row from public.fish_transfers where id=p_transfer_id and farm_id=fid for update;
 if not found or transfer_row.reversed_at is not null then raise exception 'Active transfer not found' using errcode='P0002';end if;
 insert into public.fish_transfer_revisions(farm_id,transfer_id,before_state,after_state,actor_user_id)
 values(fid,transfer_row.id,to_jsonb(transfer_row),jsonb_build_object('transferred_at',p_transferred_at,'reason',trim(p_reason),'observations',coalesce(p_observations,'')),auth.uid()) returning id into revision_id;
 update public.fish_transfers set transferred_at=p_transferred_at,reason=trim(p_reason),observations=coalesce(p_observations,'') where id=transfer_row.id;
 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(fid,auth.uid(),'FISH_TRANSFER_DETAILS_EDITED','fish_transfers',transfer_row.id,jsonb_build_object('revision_id',revision_id));
 return revision_id;
end $$;
revoke all on function public.update_fish_transfer_details(uuid,timestamptz,text,text) from public,anon;
grant execute on function public.update_fish_transfer_details(uuid,timestamptz,text,text) to authenticated;

create or replace function public.get_farm_transfer_summary()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_permission(fid,'stocking.read') or private.has_farm_permission(fid,'stocking.write')) then raise exception 'Transfer read permission required' using errcode='42501';end if;
 return jsonb_build_object(
  'totalTransfers',(select count(*) from public.fish_transfers where farm_id=fid and reversed_at is null),
  'fishTransferred',(select coalesce(sum(quantity_received),0) from public.fish_transfers where farm_id=fid and reversed_at is null),
  'thisMonth',(select count(*) from public.fish_transfers where farm_id=fid and reversed_at is null and transferred_at>=date_trunc('month',current_date)),
  'pondsInvolved',(select count(distinct p.id) from public.ponds p where p.farm_id=fid and p.status='ACTIVE' and exists(select 1 from public.fish_transfers t where t.farm_id=fid and t.reversed_at is null and (t.source_pond_id=p.id or t.destination_pond_id=p.id))),
  'productionCostMoved',(select coalesce(sum(transfer_cost),0) from public.fish_transfers where farm_id=fid and reversed_at is null));
end $$;
revoke all on function public.get_farm_transfer_summary() from public,anon;
grant execute on function public.get_farm_transfer_summary() to authenticated;

create function public.get_farm_transfer_batches_v2()
returns table(id uuid,pond_id uuid,species_id uuid,species_name text,batch_code text,live_quantity integer,stocked_at timestamptz)
language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_permission(fid,'stocking.read') or private.has_farm_permission(fid,'stocking.write')) then raise exception 'Transfer read permission required' using errcode='42501';end if;
 return query select b.id,b.pond_id,b.species_id,s.common_name,b.batch_code,b.live_quantity,b.stocked_at
 from public.production_batches b join public.fish_species s on s.id=b.species_id
 where b.farm_id=fid and b.live_quantity>0 and not b.is_closed order by b.pond_id,b.stocked_at,b.id;
end $$;
revoke all on function public.get_farm_transfer_batches_v2() from public,anon;
grant execute on function public.get_farm_transfer_batches_v2() to authenticated;

create function public.get_farm_transfer_records(p_page integer default 1,p_search text default '',p_from date default null,p_to date default null,p_pond_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid; total bigint; records jsonb;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_permission(fid,'stocking.read') or private.has_farm_permission(fid,'stocking.write')) then raise exception 'Transfer read permission required' using errcode='42501';end if;
 if p_page is null or p_page<1 or p_page>10000 or char_length(coalesce(p_search,''))>100 or p_from is not null and p_to is not null and p_from>p_to then raise exception 'Invalid transfer filters' using errcode='22023';end if;
 select count(*) into total from public.fish_transfers t where t.farm_id=fid and (p_search='' or t.reason ilike '%'||p_search||'%') and (p_from is null or t.transferred_at>=p_from) and (p_to is null or t.transferred_at<p_to+1) and (p_pond_id is null or t.source_pond_id=p_pond_id or t.destination_pond_id=p_pond_id);
 select coalesce(jsonb_agg(x.row_data order by x.transferred_at desc),'[]'::jsonb) into records from (
  select t.transferred_at,to_jsonb(t)||jsonb_build_object('source_pond',jsonb_build_object('name',sp.name),'destination_pond',jsonb_build_object('name',dp.name),'source_batch',jsonb_build_object('batch_code',sb.batch_code),'destination_batch',jsonb_build_object('batch_code',db.batch_code),'species',jsonb_build_object('common_name',s.common_name)) row_data
  from public.fish_transfers t join public.ponds sp on sp.id=t.source_pond_id join public.ponds dp on dp.id=t.destination_pond_id
  join public.production_batches sb on sb.id=t.source_batch_id join public.production_batches db on db.id=t.destination_batch_id join public.fish_species s on s.id=t.species_id
  where t.farm_id=fid and (p_search='' or t.reason ilike '%'||p_search||'%') and (p_from is null or t.transferred_at>=p_from) and (p_to is null or t.transferred_at<p_to+1) and (p_pond_id is null or t.source_pond_id=p_pond_id or t.destination_pond_id=p_pond_id)
  order by t.transferred_at desc limit 10 offset (p_page-1)*10
 ) x;
 return jsonb_build_object('records',records,'total',total,'page',p_page,'limit',10);
end $$;
revoke all on function public.get_farm_transfer_records(integer,text,date,date,uuid) from public,anon;
grant execute on function public.get_farm_transfer_records(integer,text,date,date,uuid) to authenticated;

create function public.record_aqua_equipment_maintenance_with_cash(p_equipment_id uuid,p_date date,p_type text,p_description text,p_cost numeric,p_next_date date,p_technician text,p_notes text,p_production_expense numeric,p_payment_status text,p_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; maintenance_id uuid; maintenance public.equipment_maintenance_records%rowtype; cash_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'equipment.write') then raise exception 'Equipment write permission required' using errcode='42501';end if;
 if p_payment_status='PAID' and not private.has_farm_cash_permission(fid,'cash_transactions.write') then raise exception 'Cash write permission required to record paid maintenance' using errcode='42501';end if;
 maintenance_id:=public.record_aqua_equipment_maintenance(p_equipment_id,p_date,p_type,p_description,p_cost,p_next_date,p_technician,p_notes,p_production_expense,p_payment_status,p_key);
 select * into maintenance from public.equipment_maintenance_records where id=maintenance_id and farm_id=fid for update;
 if maintenance.payment_status='PAID' and maintenance.cost>0 and not exists(select 1 from public.farm_cash_transactions where farm_id=fid and linked_type='EQUIPMENT_MAINTENANCE' and linked_id=maintenance.id and transaction_type='EXPENSE') then
  insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,linked_type,linked_id,created_by)
  values(fid,'EXPENSE',maintenance.maintained_at,maintenance.cost,'Equipment maintenance','Paid maintenance: '||maintenance.description,'EQUIPMENT_MAINTENANCE',maintenance.id,auth.uid()) returning id into cash_id;
 end if;
 return maintenance_id;
end $$;
revoke all on function public.record_aqua_equipment_maintenance_with_cash(uuid,date,text,text,numeric,date,text,text,numeric,text,uuid) from public,anon;
grant execute on function public.record_aqua_equipment_maintenance_with_cash(uuid,date,text,text,numeric,date,text,text,numeric,text,uuid) to authenticated;

create function public.pay_aqua_equipment_maintenance(p_maintenance_id uuid,p_paid_at date)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; maintenance public.equipment_maintenance_records%rowtype; cash_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'equipment.write') or not private.has_farm_cash_permission(fid,'cash_transactions.write') then raise exception 'Equipment and cash write permissions are required' using errcode='42501';end if;
 if p_paid_at is null or p_paid_at>current_date then raise exception 'Payment date is invalid' using errcode='22023';end if;
 select * into maintenance from public.equipment_maintenance_records where id=p_maintenance_id and farm_id=fid for update;
 if not found then raise exception 'Maintenance record not found' using errcode='P0002';end if;
 select id into cash_id from public.farm_cash_transactions where farm_id=fid and linked_type='EQUIPMENT_MAINTENANCE' and linked_id=maintenance.id and transaction_type='EXPENSE';
 if cash_id is not null then return cash_id;end if;
 if maintenance.payment_status='PAID' then raise exception 'Paid maintenance is missing its linked cash transaction' using errcode='23514';end if;
 update public.equipment_maintenance_records set payment_status='PAID' where id=maintenance.id;
 if maintenance.cost>0 then
  insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,linked_type,linked_id,created_by)
  values(fid,'EXPENSE',p_paid_at,maintenance.cost,'Equipment maintenance','Paid maintenance: '||maintenance.description,'EQUIPMENT_MAINTENANCE',maintenance.id,auth.uid()) returning id into cash_id;
 end if;
 return cash_id;
end $$;
revoke all on function public.pay_aqua_equipment_maintenance(uuid,date) from public,anon;
grant execute on function public.pay_aqua_equipment_maintenance(uuid,date) to authenticated;

create function public.get_aqua_finance_obligations()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_cash_permission(fid,'cash_transactions.read') or private.has_farm_permission(fid,'financial_reports.read')) then raise exception 'Finance read permission required' using errcode='42501';end if;
 return jsonb_build_object(
  'receivables',coalesce((select jsonb_agg(jsonb_build_object('sale_id',s.id,'sale_number',s.sale_number,'sale_date',s.sold_at,'customer',coalesce(c.name,'Walk-in customer'),'total_amount',s.total_amount,'amount_paid',s.paid_amount,'balance',s.total_amount-s.paid_amount,'payment_status',s.payment_status) order by s.sold_at desc) from public.farm_sales s left join public.farm_customers c on c.id=s.customer_id and c.farm_id=s.farm_id where s.farm_id=fid and s.status='OPEN' and s.total_amount>s.paid_amount),'[]'::jsonb),
  'payables',coalesce((select jsonb_agg(jsonb_build_object('maintenance_id',m.id,'equipment',e.equipment_name,'description',m.description,'amount_owed',m.cost,'amount_paid',0,'balance',m.cost,'due_date',m.next_maintenance_at,'payment_status',m.payment_status,'recorded_at',m.maintained_at) order by m.maintained_at desc) from public.equipment_maintenance_records m join public.farm_equipment e on e.id=m.equipment_id and e.farm_id=m.farm_id where m.farm_id=fid and m.payment_status='UNPAID' and m.cost>0),'[]'::jsonb));
end $$;
revoke all on function public.get_aqua_finance_obligations() from public,anon;
grant execute on function public.get_aqua_finance_obligations() to authenticated;

-- Startup recovery must recognize paid allocations from the newer Sales module.
-- Partial payments recover only their proportional share; no second cash entry
-- or production expense is created here.
create or replace function public.record_startup_recovery_for_sale()
returns trigger language plpgsql security definer set search_path='' as $$
declare original public.startup_recovery_transactions%rowtype; policy public.startup_recovery_policies%rowtype;
 payment public.farm_sale_payments%rowtype; farm_sale public.farm_sales%rowtype; harvest public.harvest_events%rowtype;
 recovered numeric; calculated numeric; cap numeric; target_harvest_id uuid; payment_ratio numeric;
begin
 if new.transaction_type='REVERSAL' and new.reversal_of is not null then
  select * into original from public.startup_recovery_transactions where sale_cash_transaction_id=new.reversal_of and transaction_type='CONTRIBUTION';
  if found and not exists(select 1 from public.startup_recovery_transactions where reversal_of=original.id) then
   insert into public.startup_recovery_transactions(farm_id,transaction_type,policy_id,sale_cash_transaction_id,harvest_id,amount,reversal_of,created_by)
   values(new.farm_id,'REVERSAL',original.policy_id,new.reversal_of,original.harvest_id,original.amount,original.id,new.created_by);
  end if;
  return new;
 end if;
 if new.transaction_type<>'RECEIPT' or new.linked_id is null then return new;end if;
 if new.linked_type='HARVEST' then
  select * into harvest from public.harvest_events where id=new.linked_id and farm_id=new.farm_id;if not found then return new;end if;
  select id into target_harvest_id from public.harvest_events where id=harvest.id;
 elsif new.linked_type='SALE_PAYMENT' then
  select * into payment from public.farm_sale_payments where id=new.linked_id and farm_id=new.farm_id and reversed_at is null;if not found then return new;end if;
  select * into farm_sale from public.farm_sales where id=payment.sale_id and farm_id=new.farm_id and status='OPEN';if not found then return new;end if;
  select a.harvest_id into target_harvest_id from public.farm_sale_allocations a where a.sale_id=farm_sale.id order by a.id limit 1;
  if target_harvest_id is null then return new;end if;
  select * into harvest from public.harvest_events where id=target_harvest_id and farm_id=new.farm_id;if not found then return new;end if;
 else return new;
 end if;
 select * into policy from public.startup_recovery_policies where farm_id=new.farm_id and is_active for update;
 if not found or new.transaction_date<policy.effective_date then return new;end if;
 if new.linked_type='SALE_PAYMENT' then
  payment_ratio:=case when farm_sale.total_amount>0 then least(1,new.amount/farm_sale.total_amount) else 0 end;
  calculated:=case policy.recovery_method when 'PER_KG' then farm_sale.weight_kg*payment_ratio*policy.recovery_rate when 'PERCENTAGE_OF_SALES' then new.amount*policy.recovery_rate/100 when 'PER_FISH' then farm_sale.fish_quantity*payment_ratio*policy.recovery_rate else 0 end;
 else
  calculated:=case policy.recovery_method when 'PER_KG' then coalesce(harvest.total_weight_kg,0)*policy.recovery_rate when 'PERCENTAGE_OF_SALES' then new.amount*policy.recovery_rate/100 when 'PER_FISH' then harvest.quantity*policy.recovery_rate else 0 end;
 end if;
 select coalesce(sum(case when transaction_type='CONTRIBUTION' then amount else -amount end),0) into recovered from public.startup_recovery_transactions where farm_id=new.farm_id and policy_id=policy.id;
 cap:=greatest(0,policy.original_target-recovered);calculated:=least(round(calculated,2),cap);
 if calculated>0 then insert into public.startup_recovery_transactions(farm_id,transaction_type,policy_id,sale_cash_transaction_id,harvest_id,amount,created_by) values(new.farm_id,'CONTRIBUTION',policy.id,new.id,target_harvest_id,calculated,new.created_by);end if;
 return new;
end $$;

-- Linked cash rows are governed by their owning operation so balances, stock,
-- recovery contributions and cash cannot be reversed independently.
create or replace function public.reverse_farm_cash_transaction(p_transaction_id uuid,p_reason text,p_date date default current_date)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; original public.farm_cash_transactions%rowtype; reversal_id uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE' and private.has_farm_cash_permission(m.farm_id,'cash_transactions.write');
 if fid is null then raise exception 'Cash transaction write permission required' using errcode='42501';end if;
 if p_reason is null or char_length(btrim(p_reason)) not between 3 and 500 or p_date is null then raise exception 'A reason and valid reversal date are required' using errcode='22023';end if;
 select * into original from public.farm_cash_transactions where id=p_transaction_id and farm_id=fid for update;
 if not found or original.transaction_type='REVERSAL' then raise exception 'Cash transaction not found' using errcode='P0002';end if;
 if original.linked_type is not null then raise exception 'Reverse this linked transaction from its source module' using errcode='22023';end if;
 if exists(select 1 from public.farm_cash_transactions where reversal_of=original.id) then raise exception 'This transaction has already been reversed' using errcode='23505';end if;
 update public.farm_cash_transactions set reversed_at=now() where id=original.id;
 insert into public.farm_cash_transactions(farm_id,transaction_type,transaction_date,amount,category,description,reference,reversal_of,created_by)
 values(fid,'REVERSAL',p_date,original.amount,original.category,btrim(p_reason),original.reference,original.id,auth.uid()) returning id into reversal_id;
 return reversal_id;
end $$;
revoke all on function public.reverse_farm_cash_transaction(uuid,text,date) from public,anon;
grant execute on function public.reverse_farm_cash_transaction(uuid,text,date) to authenticated;

commit;
