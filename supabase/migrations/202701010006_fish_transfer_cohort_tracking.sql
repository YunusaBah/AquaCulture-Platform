-- Traceable fish transfers between production cohorts and ponds.
-- Transfers are not stocking events. All population and cost movements are atomic.
begin;

alter table public.production_batches
  alter column stocking_event_id drop not null,
  add column if not exists parent_batch_id uuid references public.production_batches(id) on delete restrict,
  add column if not exists origin_batch_id uuid references public.production_batches(id) on delete restrict,
  add column if not exists cohort_type text not null default 'STOCKING'
    check (cohort_type in ('STOCKING','TRANSFER'));

alter table public.operational_population_movements
  drop constraint if exists operational_population_movements_movement_type_check;
alter table public.operational_population_movements
  add constraint operational_population_movements_movement_type_check
  check (movement_type in ('STOCKING','MORTALITY','HARVEST','ADJUSTMENT','TRANSFER_OUT','TRANSFER_IN'));

alter table public.production_population_allocations
  drop constraint if exists production_population_allocations_allocation_method_check;
alter table public.production_population_allocations
  add constraint production_population_allocations_allocation_method_check
  check (allocation_method in ('STOCKING_SOURCE','OLDEST_LIVE_COHORT','UNRESOLVED_ADJUSTMENT','TRANSFER_SOURCE','TRANSFER_DESTINATION'));

alter table public.production_cost_ledger
  drop constraint if exists production_cost_ledger_entry_type_check;
alter table public.production_cost_ledger
  add constraint production_cost_ledger_entry_type_check
  check (entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','MORTALITY_LOSS','HARVEST_COST','ADJUSTMENT','TRANSFER_IN','TRANSFER_OUT'));

create table public.fish_transfers (
 id uuid primary key default gen_random_uuid(),
 farm_id uuid not null references public.farms(id) on delete cascade,
 source_pond_id uuid not null references public.ponds(id) on delete restrict,
 destination_pond_id uuid not null references public.ponds(id) on delete restrict,
 source_batch_id uuid not null references public.production_batches(id) on delete restrict,
 destination_batch_id uuid references public.production_batches(id) on delete restrict,
 species_id uuid not null references public.fish_species(id) on delete restrict,
 quantity_sent integer not null check(quantity_sent>0),
 transport_losses integer not null default 0 check(transport_losses>=0 and transport_losses<=quantity_sent),
 quantity_received integer generated always as (quantity_sent-transport_losses) stored,
 transfer_cost numeric(14,2) not null default 0 check(transfer_cost>=0),
 source_cost_removed numeric(14,2) not null default 0 check(source_cost_removed>=0),
 transport_loss_cost numeric(14,2) not null default 0 check(transport_loss_cost>=0),
 reason text not null check(char_length(trim(reason)) between 3 and 80),
 observations text not null default '' check(char_length(observations)<=2000),
 transferred_at timestamptz not null,
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(),
 constraint fish_transfers_different_ponds check(source_pond_id<>destination_pond_id),
 constraint fish_transfers_positive_receipt check(quantity_sent>transport_losses)
);
create index fish_transfers_farm_date_idx on public.fish_transfers(farm_id,transferred_at desc);
create index fish_transfers_source_batch_idx on public.fish_transfers(source_batch_id,transferred_at desc);
create index fish_transfers_destination_batch_idx on public.fish_transfers(destination_batch_id);
create index fish_transfers_species_idx on public.fish_transfers(farm_id,species_id,transferred_at desc);
create index production_batches_parent_batch_idx on public.production_batches(parent_batch_id) where parent_batch_id is not null;
create index production_batches_origin_batch_idx on public.production_batches(origin_batch_id) where origin_batch_id is not null;

alter table public.fish_transfers enable row level security;
create policy fish_transfers_read on public.fish_transfers for select to authenticated
 using(private.has_farm_permission(farm_id,'stocking.read') or private.has_farm_permission(farm_id,'population.read'));
revoke all on public.fish_transfers from anon,authenticated;
grant select on public.fish_transfers to authenticated;

create or replace function private.sync_costing_population_adjustment()
returns trigger language plpgsql security definer set search_path='' as $$
declare b record; left_count integer; take_count integer; cohort_id uuid; transfer_row record;
begin
 if new.movement_type='STOCKING' then
  select id into cohort_id from public.production_batches where stocking_event_id=new.source_id and farm_id=new.farm_id;
  if cohort_id is not null then
   insert into public.production_population_allocations values(new.id,cohort_id,new.quantity_delta,'STOCKING_SOURCE') on conflict do nothing;
  end if;
 elsif new.movement_type='ADJUSTMENT' then
  left_count:=abs(new.quantity_delta);
  if new.quantity_delta>0 then
   select id into cohort_id from public.production_batches where farm_id=new.farm_id and pond_id=new.pond_id and species_id=new.species_id order by stocked_at,id limit 1;
   if cohort_id is null then raise exception 'No batch for population adjustment' using errcode='23514'; end if;
   update public.production_batches set live_quantity=live_quantity+left_count,cost_complete=false,is_closed=false where id=cohort_id;
   insert into public.production_population_allocations values(new.id,cohort_id,left_count,'UNRESOLVED_ADJUSTMENT');
  else
   for b in select id,live_quantity from public.production_batches where farm_id=new.farm_id and pond_id=new.pond_id and species_id=new.species_id and live_quantity>0 order by stocked_at,id for update loop
    exit when left_count=0; take_count:=least(left_count,b.live_quantity);
    update public.production_batches set live_quantity=live_quantity-take_count,cost_complete=false,is_closed=(live_quantity-take_count=0) where id=b.id;
    insert into public.production_population_allocations values(new.id,b.id,-take_count,'UNRESOLVED_ADJUSTMENT'); left_count:=left_count-take_count;
   end loop;
   if left_count>0 then raise exception 'Adjustment exceeds batch population' using errcode='23514'; end if;
  end if;
 elsif new.movement_type in ('TRANSFER_OUT','TRANSFER_IN') then
  select * into transfer_row from public.fish_transfers where id=new.source_id and farm_id=new.farm_id;
  if not found then raise exception 'Transfer reference not found' using errcode='23503'; end if;
  cohort_id:=case when new.movement_type='TRANSFER_OUT' then transfer_row.source_batch_id else transfer_row.destination_batch_id end;
  if cohort_id is null then raise exception 'Transfer cohort is not available' using errcode='23514'; end if;
  insert into public.production_population_allocations(movement_id,batch_id,quantity_delta,allocation_method)
  values(new.id,cohort_id,new.quantity_delta,case when new.movement_type='TRANSFER_OUT' then 'TRANSFER_SOURCE' else 'TRANSFER_DESTINATION' end);
 end if;
 return new;
end $$;

create or replace function public.get_farm_transfer_batches()
returns table(id uuid,pond_id uuid,species_id uuid,live_quantity integer,stocked_at timestamptz)
language plpgsql stable security definer set search_path='' as $$
declare fid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not (private.has_farm_permission(fid,'stocking.read') or private.has_farm_permission(fid,'stocking.write')) then
  raise exception 'Not authorized' using errcode='42501';
 end if;
 return query select b.id,b.pond_id,b.species_id,b.live_quantity,b.stocked_at
 from public.production_batches b where b.farm_id=fid and b.live_quantity>0 and not b.is_closed
 order by b.pond_id,b.stocked_at,b.id;
end $$;
revoke all on function public.get_farm_transfer_batches() from public,anon;
grant execute on function public.get_farm_transfer_batches() to authenticated;

-- Reconciliation treats transfers as cost movement between cohorts, not new farm expenditure.
create or replace view public.production_batch_cost_summary with (security_invoker=true) as
 select b.id batch_id,b.farm_id,b.pond_id,b.species_id,b.stocking_event_id,b.initial_quantity,b.live_quantity,
 coalesce(sum(l.amount) filter(where l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT','TRANSFER_IN')),0) total_cost_added,
 coalesce(sum(l.amount) filter(where l.entry_type='MORTALITY_LOSS'),0) mortality_loss,
 coalesce(sum(l.amount) filter(where l.entry_type='HARVEST_COST'),0) harvested_cost,
 b.remaining_cost,case when b.cost_complete and b.live_quantity>0 then b.remaining_cost/b.live_quantity end average_cost_per_live_fish,b.is_closed,
 b.cost_complete,b.feed_quantity_kg,b.feed_quantity_litre,b.mortality_quantity,b.harvested_quantity,
 coalesce(sum(l.amount) filter(where l.entry_type='FEED'),0) feed_cost,
 coalesce(sum(l.amount) filter(where l.entry_type='DIRECT_EXPENSE'),0) direct_expenses,
 coalesce(sum(l.amount) filter(where l.entry_type='TRANSFER_OUT'),0) transfer_out_cost
 from public.production_batches b left join public.production_cost_ledger l on l.batch_id=b.id group by b.id;
grant select on public.production_batch_cost_summary to authenticated;

create or replace view public.production_batch_reconciliation with (security_invoker=true) as
select b.id batch_id,b.farm_id,b.pond_id,b.stocking_event_id,b.live_quantity,b.cost_complete,b.remaining_cost,
 coalesce(sum(l.amount) filter(where l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT','TRANSFER_IN')),0) cost_added,
 coalesce(sum(l.amount) filter(where l.entry_type='MORTALITY_LOSS'),0) mortality_loss,
 coalesce(sum(l.amount) filter(where l.entry_type='HARVEST_COST'),0) harvested_cost,
 coalesce(sum(l.amount) filter(where l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT','TRANSFER_IN')),0)
  -coalesce(sum(l.amount) filter(where l.entry_type in ('MORTALITY_LOSS','HARVEST_COST','TRANSFER_OUT')),0) expected_remaining_cost,
 case when b.cost_complete then b.remaining_cost-(
  coalesce(sum(l.amount) filter(where l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT','TRANSFER_IN')),0)
  -coalesce(sum(l.amount) filter(where l.entry_type in ('MORTALITY_LOSS','HARVEST_COST','TRANSFER_OUT')),0)) else null end cost_variance,
 coalesce(sum(l.amount) filter(where l.entry_type='TRANSFER_OUT'),0) transfer_out_cost,
 coalesce(sum(l.amount) filter(where l.entry_type='TRANSFER_IN'),0) transfer_in_cost
from public.production_batches b left join public.production_cost_ledger l on l.batch_id=b.id group by b.id;
grant select on public.production_batch_reconciliation to authenticated;

create or replace function public.record_fish_transfer(
 p_source_pond_id uuid,
 p_source_batch_id uuid,
 p_destination_pond_id uuid,
 p_quantity_sent integer,
 p_transport_losses integer,
 p_transferred_at timestamptz,
 p_reason text,
 p_observations text default ''
)
returns uuid language plpgsql security definer set search_path='' as $$
declare
 fid uuid; transfer_id uuid; dest_batch_id uuid; source_batch record;
 transferred_cost numeric(14,2); source_cost_removed numeric(14,2); loss_cost numeric(14,2); received integer; out_movement uuid; in_movement uuid;
 first_pond uuid; second_pond uuid;
begin
 select m.farm_id into fid
 from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'stocking.write') then
  raise exception 'Not authorized' using errcode='42501';
 end if;
 if p_source_pond_id is null or p_source_batch_id is null or p_destination_pond_id is null or p_transferred_at is null then
  raise exception 'Source, destination, cohort and transfer date are required' using errcode='22023';
 end if;
 if p_source_pond_id=p_destination_pond_id then raise exception 'Source and destination ponds must differ' using errcode='22023'; end if;
 if p_quantity_sent is null or p_quantity_sent<=0 or p_transport_losses is null or p_transport_losses<0 or p_transport_losses>=p_quantity_sent then
  raise exception 'Transfer quantity and transport losses are invalid' using errcode='22023';
 end if;
 if nullif(trim(p_reason),'') is null or char_length(trim(p_reason))>80 or char_length(coalesce(p_observations,''))>2000 then
  raise exception 'A valid transfer reason is required' using errcode='22023';
 end if;

 -- Lock ponds in deterministic order to avoid deadlocks between opposite transfers.
 first_pond:=least(p_source_pond_id,p_destination_pond_id);
 second_pond:=greatest(p_source_pond_id,p_destination_pond_id);
 perform 1 from public.ponds where id=first_pond and farm_id=fid for update;
 if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
 perform 1 from public.ponds where id=second_pond and farm_id=fid for update;
 if not found then raise exception 'Pond not found' using errcode='P0002'; end if;

 select * into source_batch from public.production_batches
 where id=p_source_batch_id and farm_id=fid and pond_id=p_source_pond_id and live_quantity>0 and not is_closed
 for update;
 if not found then raise exception 'Source production group is not active in the selected pond' using errcode='P0002'; end if;
 if p_quantity_sent>source_batch.live_quantity then raise exception 'Transfer exceeds the available fish in this production group' using errcode='23514'; end if;
 if not private.has_farm_permission(fid,'stocking.write') then raise exception 'Not authorized' using errcode='42501'; end if;

 received:=p_quantity_sent-p_transport_losses;
 source_cost_removed:=case when p_quantity_sent=source_batch.live_quantity then round(source_batch.remaining_cost,2)
   else round(source_batch.remaining_cost*p_quantity_sent/source_batch.live_quantity,2) end;
 transferred_cost:=case when p_quantity_sent=source_batch.live_quantity then round(source_cost_removed*received/p_quantity_sent,2)
   else round(source_batch.remaining_cost*received/source_batch.live_quantity,2) end;
 loss_cost:=greatest(0,source_cost_removed-transferred_cost);

 insert into public.fish_transfers(farm_id,source_pond_id,destination_pond_id,source_batch_id,species_id,
  quantity_sent,transport_losses,transfer_cost,source_cost_removed,transport_loss_cost,reason,observations,transferred_at,created_by)
 values(fid,p_source_pond_id,p_destination_pond_id,p_source_batch_id,source_batch.species_id,
  p_quantity_sent,p_transport_losses,transferred_cost,source_cost_removed,loss_cost,trim(p_reason),coalesce(p_observations,''),p_transferred_at,auth.uid())
 returning id into transfer_id;

 update public.production_batches
 set live_quantity=live_quantity-p_quantity_sent,
     remaining_cost=greatest(0,remaining_cost-source_cost_removed),
     mortality_quantity=mortality_quantity+p_transport_losses,
     is_closed=(live_quantity-p_quantity_sent=0)
 where id=p_source_batch_id;

 insert into public.production_batches(farm_id,stocking_event_id,pond_id,species_id,initial_quantity,
  initial_fingerling_cost,stocked_at,live_quantity,remaining_cost,is_closed,cost_complete,parent_batch_id,origin_batch_id,cohort_type)
 values(fid,null,p_destination_pond_id,source_batch.species_id,received,transferred_cost,p_transferred_at,
  received,transferred_cost,false,source_batch.cost_complete,p_source_batch_id,
  coalesce(source_batch.origin_batch_id,source_batch.id),'TRANSFER')
 returning id into dest_batch_id;

 update public.fish_transfers set destination_batch_id=dest_batch_id where id=transfer_id;

 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,note,actor_user_id)
 values(fid,p_source_pond_id,source_batch.species_id,'TRANSFER_OUT',-p_quantity_sent,transfer_id,
  'Transferred to pond '||p_destination_pond_id::text,auth.uid()) returning id into out_movement;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,note,actor_user_id)
 values(fid,p_destination_pond_id,source_batch.species_id,'TRANSFER_IN',received,transfer_id,
  'Transferred from pond '||p_source_pond_id::text,auth.uid()) returning id into in_movement;

 insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id,occurred_at)
 values(fid,dest_batch_id,'TRANSFER_IN',transferred_cost,received,'fish_transfers',transfer_id,
  'Carried-forward production cost from source cohort',auth.uid(),p_transferred_at)
 on conflict(batch_id,entry_type,source_type,source_id) do nothing;
 insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id,occurred_at)
 values(fid,p_source_batch_id,'TRANSFER_OUT',transferred_cost,received,'fish_transfers',transfer_id,
  'Production cost carried to destination cohort',auth.uid(),p_transferred_at)
 on conflict(batch_id,entry_type,source_type,source_id) do nothing;
 if loss_cost>0 then
  insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id)
  values(fid,p_source_batch_id,'MORTALITY_LOSS',loss_cost,p_transport_losses,'fish_transfers',transfer_id,
   'Fish lost during transport',auth.uid()) on conflict(batch_id,entry_type,source_type,source_id) do nothing;
 end if;

 insert into public.audit_logs(farm_id,actor_user_id,action,entity_type,entity_id,metadata)
 values(fid,auth.uid(),'FISH_TRANSFER_RECORDED','fish_transfers',transfer_id,
  jsonb_build_object('source_pond_id',p_source_pond_id,'destination_pond_id',p_destination_pond_id,
   'source_batch_id',p_source_batch_id,'destination_batch_id',dest_batch_id,
   'quantity_sent',p_quantity_sent,'transport_losses',p_transport_losses,'quantity_received',received,
   'transfer_cost',transferred_cost,'source_cost_removed',source_cost_removed,'transport_loss_cost',loss_cost,'reason',trim(p_reason)));
 return transfer_id;
end $$;

revoke all on function public.record_fish_transfer(uuid,uuid,uuid,integer,integer,timestamptz,text,text) from public,anon;
grant execute on function public.record_fish_transfer(uuid,uuid,uuid,integer,integer,timestamptz,text,text) to authenticated;

commit;
