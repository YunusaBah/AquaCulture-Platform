-- Correct and extend production costing. Historical operations that cannot be
-- assigned to a cohort with evidence remain explicitly incomplete.
begin;

alter table public.production_batches
 add column if not exists cost_complete boolean not null default true,
 add column if not exists feed_quantity_kg numeric(16,3) not null default 0 check(feed_quantity_kg>=0),
 add column if not exists feed_quantity_litre numeric(16,3) not null default 0 check(feed_quantity_litre>=0),
 add column if not exists mortality_quantity integer not null default 0 check(mortality_quantity>=0),
 add column if not exists harvested_quantity integer not null default 0 check(harvested_quantity>=0),
 add column if not exists harvested_cost numeric(14,2) not null default 0 check(harvested_cost>=0);
alter table public.feed_purchase_lots add column if not exists pellet_size text;
alter table public.feed_purchase_lots alter column quantity_purchased type numeric(18,6), alter column quantity_remaining type numeric(18,6);
alter table public.feed_consumption_lots alter column quantity type numeric(18,6);
alter table public.production_batches alter column feed_quantity_kg type numeric(18,6), alter column feed_quantity_litre type numeric(18,6);
alter table public.production_cost_ledger alter column quantity type numeric(18,6);
alter table public.feeding_events add column if not exists cost_status text not null default 'MANUAL_UNCOSTED' check(cost_status in ('FIFO_COSTED','MANUAL_VALUED','MANUAL_UNCOSTED','ALLOCATION_INCOMPLETE')),
 add column if not exists allocation_method text check(allocation_method in ('EXPLICIT_BATCH','PROPORTIONAL_LIVE_POPULATION','UNALLOCATED')),
 add column if not exists batch_id uuid references public.production_batches(id) on delete restrict,
 add column if not exists feed_formulation text,
 add column if not exists pellet_size text,
 add column if not exists live_population_at_fed integer check(live_population_at_fed is null or live_population_at_fed>=0),
 add column if not exists cost_per_live_fish numeric(18,6) check(cost_per_live_fish is null or cost_per_live_fish>=0);
alter table public.mortality_events add column if not exists batch_id uuid references public.production_batches(id) on delete restrict;
alter table public.mortality_events add column if not exists costing_complete boolean not null default true;
alter table public.harvest_events add column if not exists batch_id uuid references public.production_batches(id) on delete restrict,
 add column if not exists average_fish_weight_g numeric(12,3) check(average_fish_weight_g is null or average_fish_weight_g>0),
 add column if not exists total_weight_kg numeric(14,3) check(total_weight_kg is null or total_weight_kg>0),
 add column if not exists selling_price_per_kg numeric(14,2) check(selling_price_per_kg is null or selling_price_per_kg>=0),
 add column if not exists production_cost numeric(14,2) check(production_cost is null or production_cost>=0),
 add column if not exists costing_complete boolean not null default true,
 add column if not exists production_cost_per_kg numeric(18,6) generated always as (case when total_weight_kg>0 and production_cost is not null then production_cost/total_weight_kg end) stored;

create table public.production_population_allocations(
 movement_id uuid not null references public.operational_population_movements(id) on delete restrict,
 batch_id uuid not null references public.production_batches(id) on delete restrict,
 quantity_delta integer not null check(quantity_delta<>0), allocation_method text not null check(allocation_method in ('STOCKING_SOURCE','OLDEST_LIVE_COHORT','UNRESOLVED_ADJUSTMENT')),
 primary key(movement_id,batch_id)
);
-- Reconstruct cohort populations chronologically. Ambiguous positive count
-- adjustments use oldest-live solely to reconcile counts and mark cost incomplete.
do $$ declare mv record; b record; cohort_id uuid; left_count integer; take_count integer; begin
 update public.production_batches set live_quantity=0,is_closed=false,cost_complete=true,remaining_cost=initial_fingerling_cost;
 for mv in select * from public.operational_population_movements order by created_at,id loop
  if mv.movement_type='STOCKING' then
   select id into cohort_id from public.production_batches where stocking_event_id=mv.source_id;
   if cohort_id is not null then
    update public.production_batches set live_quantity=live_quantity+mv.quantity_delta,is_closed=false where id=cohort_id;
    insert into public.production_population_allocations values(mv.id,cohort_id,mv.quantity_delta,'STOCKING_SOURCE');
   end if;
  elsif mv.quantity_delta>0 then
   select id into cohort_id from public.production_batches where farm_id=mv.farm_id and pond_id=mv.pond_id and species_id=mv.species_id order by stocked_at,id limit 1;
   if cohort_id is not null then
    update public.production_batches set live_quantity=live_quantity+mv.quantity_delta,cost_complete=false where id=cohort_id;
    insert into public.production_population_allocations values(mv.id,cohort_id,mv.quantity_delta,'UNRESOLVED_ADJUSTMENT');
   end if;
  else
   left_count:=-mv.quantity_delta;
   for b in select id,live_quantity from public.production_batches where farm_id=mv.farm_id and pond_id=mv.pond_id and species_id=mv.species_id and live_quantity>0 order by stocked_at,id for update loop
    exit when left_count=0; take_count:=least(left_count,b.live_quantity);
    update public.production_batches set live_quantity=live_quantity-take_count,cost_complete=false where id=b.id;
    insert into public.production_population_allocations values(mv.id,b.id,-take_count,'OLDEST_LIVE_COHORT');
    left_count:=left_count-take_count;
   end loop;
   if left_count>0 then raise exception 'Historical population movements exceed stocked population for movement %',mv.id; end if;
  end if;
 end loop;
 update public.production_batches set is_closed=(live_quantity=0),remaining_cost=case when live_quantity=0 then 0 else initial_fingerling_cost end;
end $$;
update public.production_batches b set cost_complete=false where exists(
 select 1 from public.feeding_events f where f.farm_id=b.farm_id and f.pond_id=b.pond_id and f.fed_at>=b.stocked_at
);
create index production_population_allocations_batch_idx on public.production_population_allocations(batch_id,movement_id);
alter table public.production_population_allocations enable row level security;
create policy production_population_allocations_read on public.production_population_allocations for select to authenticated using(exists(select 1 from public.production_batches b where b.id=batch_id and private.has_farm_permission(b.farm_id,'reports.read')));
revoke all on public.production_population_allocations from anon,authenticated;
grant select on public.production_population_allocations to authenticated;
create function private.sync_costing_population_adjustment() returns trigger language plpgsql security definer set search_path='' as $$
declare b record; left_count integer; take_count integer; cohort_id uuid;
begin
 if new.movement_type='STOCKING' then
  select id into cohort_id from public.production_batches where stocking_event_id=new.source_id and farm_id=new.farm_id;
  if cohort_id is not null then insert into public.production_population_allocations values(new.id,cohort_id,new.quantity_delta,'STOCKING_SOURCE') on conflict do nothing; end if;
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
 end if;
 return new;
end $$;
revoke all on function private.sync_costing_population_adjustment() from public,anon,authenticated,service_role;
create trigger costing_population_movement_sync after insert on public.operational_population_movements for each row execute function private.sync_costing_population_adjustment();

-- Receipts: normalize mass to kg and preserve volume as litres. Never mix them.
create or replace function public.receive_feed_lot(p_feed_name text,p_feed_type text,p_brand text,p_formulation text,p_package_size numeric,p_package_unit text,p_package_count numeric,p_package_price numeric,p_purchased_at timestamptz,p_supplier text,p_lot_number text,p_pellet_size text default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; lid uuid; norm text; factor numeric; qty numeric;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'inventory.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_package_unit not in ('kg','g','lb','litre') or p_package_size<=0 or p_package_count<=0 or p_package_price<0 or nullif(trim(p_feed_name),'') is null then raise exception 'Invalid feed receipt' using errcode='22023'; end if;
 norm:=case when p_package_unit='litre' then 'litre' else 'kg' end;
 factor:=case p_package_unit when 'g' then 0.001 when 'lb' then 0.45359237 else 1 end;
 qty:=p_package_size*p_package_count*factor;
 insert into public.feed_purchase_lots(farm_id,feed_name,feed_type,brand,formulation,package_size,package_unit,package_count,quantity_purchased,quantity_remaining,normalized_unit,package_price,total_amount,unit_cost,purchased_at,supplier,lot_number,created_by,pellet_size)
 values(fid,trim(p_feed_name),trim(p_feed_type),nullif(trim(p_brand),''),nullif(trim(p_formulation),''),p_package_size,p_package_unit,p_package_count,qty,qty,norm,p_package_price,p_package_price*p_package_count,(p_package_price/p_package_size)/factor,p_purchased_at,nullif(trim(p_supplier),''),nullif(trim(p_lot_number),''),auth.uid(),nullif(trim(p_pellet_size),'')) returning id into lid;
 return lid;
end $$;

create or replace function public.record_costed_feeding(p_pond_id uuid,p_feed_name text,p_feed_type text,p_quantity numeric,p_unit text,p_fed_at timestamptz,p_observations text,p_batch_id uuid default null,p_formulation text default null,p_pellet_size text default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; normalized text; factor numeric; need_qty numeric; remaining numeric; lot record; take_qty numeric; lot_cost numeric; prior_qty numeric; total_cost numeric:=0; allocated numeric:=0; batches bigint; total_live bigint; batch_index integer:=0; qty_share numeric; qty_allocated numeric:=0; b record; share numeric; last_batch uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'feeding.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 if p_quantity<=0 or p_unit not in ('kg','g','lb','litre') then raise exception 'Invalid feeding quantity or unit' using errcode='22023'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
 normalized:=case when p_unit='litre' then 'litre' else 'kg' end;
 factor:=case p_unit when 'g' then .001 when 'lb' then .45359237 else 1 end; need_qty:=p_quantity*factor; remaining:=need_qty;
 if need_qty<>round(need_qty,6) then raise exception 'Quantity exceeds supported inventory precision' using errcode='22023'; end if;
 if p_batch_id is not null and not exists(select 1 from public.production_batches where id=p_batch_id and farm_id=fid and pond_id=p_pond_id and live_quantity>0 and not is_closed) then raise exception 'Production batch is unavailable' using errcode='P0002'; end if;
 insert into public.feeding_events(farm_id,pond_id,feed_type,quantity,unit,fed_at,cost,observations,cost_status,allocation_method,batch_id,created_by)
 values(fid,p_pond_id,trim(p_feed_type),p_quantity,p_unit,p_fed_at,0,coalesce(p_observations,''),'FIFO_COSTED',case when p_batch_id is null then 'PROPORTIONAL_LIVE_POPULATION' else 'EXPLICIT_BATCH' end,p_batch_id,auth.uid()) returning id into eid;
 update public.feeding_events set feed_formulation=nullif(trim(p_formulation),''),pellet_size=nullif(trim(p_pellet_size),'') where id=eid;
 -- Lock and consume oldest matching compatible lots. Any later error rolls back the full transaction.
 for lot in select * from public.feed_purchase_lots where farm_id=fid and feed_name=trim(p_feed_name) and feed_type=trim(p_feed_type) and coalesce(formulation,'')=coalesce(nullif(trim(p_formulation),''),'') and coalesce(pellet_size,'')=coalesce(nullif(trim(p_pellet_size),'') ,'') and normalized_unit=normalized and quantity_remaining>0 and purchased_at<=p_fed_at order by purchased_at,id for update loop
  exit when remaining<=0;
  take_qty:=least(remaining,lot.quantity_remaining);
  prior_qty:=lot.quantity_purchased-lot.quantity_remaining;
  lot_cost:=case when take_qty=lot.quantity_remaining then round(lot.total_amount,2)-round(prior_qty*lot.unit_cost,2) else round((prior_qty+take_qty)*lot.unit_cost,2)-round(prior_qty*lot.unit_cost,2) end;
  update public.feed_purchase_lots set quantity_remaining=quantity_remaining-take_qty where id=lot.id;
  insert into public.feed_consumption_lots(feeding_event_id,lot_id,quantity,cost) values(eid,lot.id,take_qty,lot_cost);
  total_cost:=total_cost+lot_cost;
  remaining:=remaining-take_qty;
 end loop;
 if remaining>0 then raise exception 'Insufficient compatible feed inventory' using errcode='23514'; end if;
 update public.feeding_events set cost=total_cost where id=eid;
 -- Allocate total cost to eligible live cohorts, with final row receiving rounding remainder.
 select count(*),coalesce(sum(live_quantity),0) into batches,total_live from public.production_batches where farm_id=fid and pond_id=p_pond_id and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id);
 if batches=0 then raise exception 'No live production batch can receive this feed cost' using errcode='23514'; end if;
 for b in select id,live_quantity from public.production_batches where farm_id=fid and pond_id=p_pond_id and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id) order by stocked_at,id for update loop
  batch_index:=batch_index+1;
  last_batch:=b.id;
  qty_share:=case when batch_index=batches then need_qty-qty_allocated else round(need_qty*b.live_quantity/total_live,6) end;
  qty_allocated:=qty_allocated+qty_share;
  if p_batch_id is not null then share:=total_cost;
  else share:=round(total_cost*b.live_quantity/(select sum(live_quantity) from public.production_batches where farm_id=fid and pond_id=p_pond_id and live_quantity>0 and not is_closed),2); end if;
  if allocated+share>total_cost then share:=total_cost-allocated; end if;
  allocated:=allocated+share;
  insert into public.feed_cost_allocations(feeding_event_id,batch_id,amount) values(eid,b.id,share);
  insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id)
  values(fid,b.id,'FEED',share,qty_share,'feeding_events',eid,'FIFO feed cost allocated by live population',auth.uid());
  update public.production_batches set remaining_cost=remaining_cost+share,feed_quantity_kg=feed_quantity_kg+case when normalized='kg' then qty_share else 0 end,feed_quantity_litre=feed_quantity_litre+case when normalized='litre' then qty_share else 0 end where id=b.id;
 end loop;
 if allocated<>total_cost then update public.feed_cost_allocations set amount=amount+(total_cost-allocated) where feeding_event_id=eid and batch_id=last_batch; update public.production_cost_ledger set amount=amount+(total_cost-allocated) where source_type='feeding_events' and source_id=eid and batch_id=last_batch; update public.production_batches set remaining_cost=remaining_cost+(total_cost-allocated) where id=last_batch; end if;
 update public.feeding_events set live_population_at_fed=(select coalesce(sum(live_quantity),0)::integer from public.production_batches where farm_id=fid and pond_id=p_pond_id and not is_closed),cost_per_live_fish=case when (select coalesce(sum(live_quantity),0) from public.production_batches where farm_id=fid and pond_id=p_pond_id and not is_closed)>0 then total_cost/(select sum(live_quantity) from public.production_batches where farm_id=fid and pond_id=p_pond_id and not is_closed) end where id=eid;
 return eid;
end $$;

-- Direct costs are separate from cash purchases and require a specific batch;
-- farm overhead needs an explicit allocation rule before it can be recorded.
create table public.production_expenses(
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete cascade,
 batch_id uuid not null references public.production_batches(id) on delete restrict,
 category text not null check(category in ('MEDICINE','PUMPING','ELECTRICITY','MAINTENANCE','LABOUR','OTHER')),
 amount numeric(14,2) not null check(amount>0),occurred_at timestamptz not null,description text not null check(char_length(trim(description)) between 3 and 500),
 created_by uuid references auth.users(id) on delete set null,created_at timestamptz not null default now()
);
create index production_expenses_farm_batch_date_idx on public.production_expenses(farm_id,batch_id,occurred_at);
alter table public.production_expenses enable row level security;
create policy production_expenses_read on public.production_expenses for select to authenticated using(private.has_farm_permission(farm_id,'reports.read'));
revoke all on public.production_expenses from anon,authenticated;
grant select on public.production_expenses to authenticated;

create function private.mark_manual_feed_cost_status() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.cost_status='MANUAL_UNCOSTED' then
  new.cost_status:=case when new.cost>0 then 'MANUAL_VALUED' else 'MANUAL_UNCOSTED' end;
  update public.production_batches set cost_complete=false where farm_id=new.farm_id and pond_id=new.pond_id and live_quantity>0;
 end if;
 return new;
end $$;
revoke all on function private.mark_manual_feed_cost_status() from public,anon,authenticated,service_role;
create trigger feeding_manual_cost_status before insert on public.feeding_events for each row execute function private.mark_manual_feed_cost_status();

create table public.production_event_allocations(
 id uuid primary key default gen_random_uuid(),farm_id uuid not null references public.farms(id) on delete cascade,
 event_type text not null check(event_type in ('MORTALITY','HARVEST')),event_id uuid not null,
 batch_id uuid not null references public.production_batches(id) on delete restrict,
 quantity integer not null check(quantity>0),production_cost numeric(14,2) check(production_cost is null or production_cost>=0),
 allocation_method text not null check(allocation_method in ('EXPLICIT_BATCH','OLDEST_LIVE_COHORT')),
 created_at timestamptz not null default now(),unique(event_type,event_id,batch_id)
);
create index production_event_allocations_farm_idx on public.production_event_allocations(farm_id,event_type,event_id);
alter table public.production_event_allocations enable row level security;
create policy production_event_allocations_read on public.production_event_allocations for select to authenticated using(private.has_farm_permission(farm_id,'reports.read'));
revoke all on public.production_event_allocations from anon,authenticated;
grant select on public.production_event_allocations to authenticated;

create or replace function public.record_costed_mortality(p_pond_id uuid,p_species_id uuid,p_quantity integer,p_occurred_at timestamptz,p_cause text,p_observations text,p_batch_id uuid default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; available integer; left_count integer; take_count integer; b record; loss numeric(14,2); method text; complete_cost boolean:=true;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'mortality.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found or not exists(select 1 from public.fish_species where id=p_species_id and farm_id=fid) then raise exception 'Pond or species not found' using errcode='P0002'; end if;
 select coalesce(sum(live_quantity),0)::integer into available from public.production_batches where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id and not is_closed;
 if p_quantity<=0 or p_quantity>available then raise exception 'Mortality exceeds available batch population' using errcode='23514'; end if;
 if p_batch_id is not null and not exists(select 1 from public.production_batches where id=p_batch_id and farm_id=fid and pond_id=p_pond_id and species_id=p_species_id and live_quantity>=p_quantity and not is_closed) then raise exception 'Batch has insufficient live fish' using errcode='23514'; end if;
 insert into public.mortality_events(farm_id,pond_id,species_id,quantity,occurred_at,suspected_cause,observations,batch_id,created_by)
 values(fid,p_pond_id,p_species_id,p_quantity,p_occurred_at,coalesce(nullif(trim(p_cause),''),'Unknown or undetermined'),coalesce(p_observations,''),p_batch_id,auth.uid()) returning id into eid;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,actor_user_id) values(fid,p_pond_id,p_species_id,'MORTALITY',-p_quantity,eid,auth.uid());
 left_count:=p_quantity; method:=case when p_batch_id is null then 'OLDEST_LIVE_COHORT' else 'EXPLICIT_BATCH' end;
 for b in select id,live_quantity,remaining_cost,cost_complete from public.production_batches where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id) order by stocked_at,id for update loop
  exit when left_count=0; take_count:=least(left_count,b.live_quantity);
  if b.cost_complete then loss:=case when take_count=b.live_quantity then b.remaining_cost else round(b.remaining_cost*take_count/b.live_quantity,2) end; else loss:=null; complete_cost:=false; end if;
  insert into public.production_event_allocations(farm_id,event_type,event_id,batch_id,quantity,production_cost,allocation_method) values(fid,'MORTALITY',eid,b.id,take_count,loss,method);
  if b.cost_complete then insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id) values(fid,b.id,'MORTALITY_LOSS',loss,take_count,'mortality_events',eid,'Accumulated production cost lost to mortality',auth.uid()); end if;
  update public.production_batches set live_quantity=live_quantity-take_count,mortality_quantity=mortality_quantity+take_count,remaining_cost=case when b.cost_complete then greatest(0,remaining_cost-loss) else remaining_cost end,is_closed=(live_quantity-take_count=0) where id=b.id;
  left_count:=left_count-take_count;
 end loop;
 update public.mortality_events set costing_complete=complete_cost where id=eid;
 return eid;
end $$;

create or replace function public.record_costed_harvest(p_pond_id uuid,p_species_id uuid,p_quantity integer,p_harvested_at timestamptz,p_notes text,p_batch_id uuid default null,p_average_weight_g numeric default null,p_total_weight_kg numeric default null,p_selling_price_per_kg numeric default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; available integer; left_count integer; take_count integer; b record; amount numeric(14,2); total_cost numeric(14,2):=0; method text; complete_cost boolean:=true;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'harvest.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found or not exists(select 1 from public.fish_species where id=p_species_id and farm_id=fid) then raise exception 'Pond or species not found' using errcode='P0002'; end if;
 if p_average_weight_g is not null and p_average_weight_g<=0 or p_total_weight_kg is not null and p_total_weight_kg<=0 then raise exception 'Harvest weight must be positive' using errcode='22023'; end if;
 select coalesce(sum(live_quantity),0)::integer into available from public.production_batches where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id and not is_closed;
 if p_quantity<=0 or p_quantity>available then raise exception 'Harvest exceeds available batch population' using errcode='23514'; end if;
 if p_batch_id is not null and not exists(select 1 from public.production_batches where id=p_batch_id and farm_id=fid and pond_id=p_pond_id and species_id=p_species_id and live_quantity>=p_quantity and not is_closed) then raise exception 'Batch has insufficient live fish' using errcode='23514'; end if;
 insert into public.harvest_events(farm_id,pond_id,species_id,quantity,harvested_at,notes,batch_id,average_fish_weight_g,total_weight_kg,selling_price_per_kg,created_by)
 values(fid,p_pond_id,p_species_id,p_quantity,p_harvested_at,coalesce(p_notes,''),p_batch_id,p_average_weight_g,coalesce(p_total_weight_kg,case when p_average_weight_g is not null then p_quantity*p_average_weight_g/1000000 end),p_selling_price_per_kg,auth.uid()) returning id into eid;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,actor_user_id) values(fid,p_pond_id,p_species_id,'HARVEST',-p_quantity,eid,auth.uid());
 left_count:=p_quantity; method:=case when p_batch_id is null then 'OLDEST_LIVE_COHORT' else 'EXPLICIT_BATCH' end;
 for b in select id,live_quantity,remaining_cost,cost_complete from public.production_batches where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id) order by stocked_at,id for update loop
  exit when left_count=0; take_count:=least(left_count,b.live_quantity);
  if b.cost_complete then amount:=case when take_count=b.live_quantity then b.remaining_cost else round(b.remaining_cost*take_count/b.live_quantity,2) end; total_cost:=total_cost+amount; else amount:=null; complete_cost:=false; end if;
  insert into public.production_event_allocations(farm_id,event_type,event_id,batch_id,quantity,production_cost,allocation_method) values(fid,'HARVEST',eid,b.id,take_count,amount,method);
  if b.cost_complete then insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id) values(fid,b.id,'HARVEST_COST',amount,take_count,'harvest_events',eid,'Accumulated production cost of harvested fish',auth.uid()); end if;
  update public.production_batches set live_quantity=live_quantity-take_count,harvested_quantity=harvested_quantity+take_count,harvested_cost=harvested_cost+coalesce(amount,0),remaining_cost=case when b.cost_complete then greatest(0,remaining_cost-amount) else remaining_cost end,is_closed=(live_quantity-take_count=0) where id=b.id;
  left_count:=left_count-take_count;
 end loop;
 update public.harvest_events set production_cost=case when complete_cost then total_cost else null end,costing_complete=complete_cost where id=eid;
 return eid;
end $$;

create or replace view public.production_batch_cost_summary with (security_invoker=true) as
 select b.id batch_id,b.farm_id,b.pond_id,b.species_id,b.stocking_event_id,b.initial_quantity,b.live_quantity,
 coalesce(sum(l.amount) filter(where l.entry_type in ('FINGERLING','FEED','DIRECT_EXPENSE','ADJUSTMENT')),0) total_cost_added,
 coalesce(sum(l.amount) filter(where l.entry_type='MORTALITY_LOSS'),0) mortality_loss,
 coalesce(sum(l.amount) filter(where l.entry_type='HARVEST_COST'),0) harvested_cost,
 b.remaining_cost,case when b.cost_complete and b.live_quantity>0 then b.remaining_cost/b.live_quantity end average_cost_per_live_fish,b.is_closed,
 b.cost_complete,b.feed_quantity_kg,b.feed_quantity_litre,b.mortality_quantity,b.harvested_quantity,
 coalesce(sum(l.amount) filter(where l.entry_type='FEED'),0) feed_cost,
 coalesce(sum(l.amount) filter(where l.entry_type='DIRECT_EXPENSE'),0) direct_expenses
 from public.production_batches b left join public.production_cost_ledger l on l.batch_id=b.id group by b.id;
grant select on public.production_batch_cost_summary to authenticated;

create function public.record_production_expense(p_batch_id uuid,p_category text,p_amount numeric,p_occurred_at timestamptz,p_description text)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'production_cost.write') then raise exception 'Not authorized' using errcode='42501'; end if;
 perform 1 from public.production_batches where id=p_batch_id and farm_id=fid and not is_closed for update;
 if not found then raise exception 'Production batch not found or closed' using errcode='P0002'; end if;
 insert into public.production_expenses(farm_id,batch_id,category,amount,occurred_at,description,created_by) values(fid,p_batch_id,p_category,p_amount,p_occurred_at,p_description,auth.uid()) returning id into eid;
 insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,source_type,source_id,description,actor_user_id) values(fid,p_batch_id,'DIRECT_EXPENSE',p_amount,'production_expenses',eid,p_description,auth.uid());
 update public.production_batches set remaining_cost=remaining_cost+p_amount where id=p_batch_id;
 return eid;
end $$;

-- Immutable linkage rows and cost ledger are readable only through farm RLS.
alter table public.feed_cost_allocations enable row level security;
revoke all on public.feed_cost_allocations from anon,authenticated;
grant select on public.feed_cost_allocations to authenticated;
revoke all on function public.receive_feed_lot(text,text,text,text,numeric,text,numeric,numeric,timestamptz,text,text,text) from public,anon;
revoke all on function public.record_costed_feeding(uuid,text,text,numeric,text,timestamptz,text,uuid,text,text) from public,anon;
revoke all on function public.record_production_expense(uuid,text,numeric,timestamptz,text) from public,anon;
revoke all on function public.record_costed_mortality(uuid,uuid,integer,timestamptz,text,text,uuid),public.record_costed_harvest(uuid,uuid,integer,timestamptz,text,uuid,numeric,numeric,numeric) from public,anon;
grant execute on function public.receive_feed_lot(text,text,text,text,numeric,text,numeric,numeric,timestamptz,text,text,text),public.record_costed_feeding(uuid,text,text,numeric,text,timestamptz,text,uuid,text,text),public.record_production_expense(uuid,text,numeric,timestamptz,text),public.record_costed_mortality(uuid,uuid,integer,timestamptz,text,text,uuid),public.record_costed_harvest(uuid,uuid,integer,timestamptz,text,uuid,numeric,numeric,numeric) to authenticated;

commit;
