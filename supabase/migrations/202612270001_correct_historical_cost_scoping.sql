-- Reconcile cost completeness using event-to-cohort evidence. The earlier
-- correction treated every older cohort in a pond as affected even when an
-- event explicitly targeted or allocated to another cohort.
begin;

-- Unallocated manual feeding applies only to cohorts stocked by the event time.
-- Explicit batch feeding affects only its named cohort.
create or replace function private.mark_manual_feed_cost_status()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.cost_status='MANUAL_UNCOSTED' then
  new.cost_status:=case when new.cost>0 then 'MANUAL_VALUED' else 'MANUAL_UNCOSTED' end;
  update public.production_batches b
  set cost_complete=false
  where b.farm_id=new.farm_id and b.pond_id=new.pond_id and b.live_quantity>0 and not b.is_closed
    and b.stocked_at<=new.fed_at
    and (new.batch_id is null or b.id=new.batch_id);
 end if;
 return new;
end $$;
revoke all on function private.mark_manual_feed_cost_status() from public,anon,authenticated,service_role;

-- Keep the manual-feed RPC's pre-insert completeness update aligned with the
-- trigger so an explicit batch does not taint other cohorts in the pond.
create or replace function public.record_manual_feeding(
 p_pond_id uuid,p_feed_name text,p_feed_type text,p_quantity numeric,p_unit text,
 p_fed_at timestamptz,p_observations text,p_batch_id uuid default null
)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; live_count integer;
begin
 select m.farm_id into fid
 from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'feeding.write') then
  raise exception 'Not authorized' using errcode='42501';
 end if;
 if p_quantity is null or p_quantity<=0 or p_quantity>100000000
    or p_unit not in ('kg','g','lb','litre') or nullif(trim(p_feed_name),'') is null
    or nullif(trim(p_feed_type),'') is null or p_fed_at is null then
  raise exception 'Invalid manual feeding details' using errcode='22023';
 end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
 if p_batch_id is not null and not exists(
  select 1 from public.production_batches
  where id=p_batch_id and farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at
    and live_quantity>0 and not is_closed
 ) then
  raise exception 'Production batch not found or unavailable at event time' using errcode='P0002';
 end if;
 select coalesce(sum(live_quantity),0)::integer into live_count
 from public.production_batches
 where farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at
   and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id);
 if live_count=0 then raise exception 'No eligible production batch in pond' using errcode='23514'; end if;

 update public.production_batches set cost_complete=false
 where farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at
   and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id);

 insert into public.feeding_events(
  farm_id,pond_id,feed_type,quantity,unit,fed_at,cost,observations,cost_status,
  allocation_method,batch_id,feed_formulation,pellet_size,live_population_at_fed,created_by
 ) values(
  fid,p_pond_id,trim(p_feed_type),p_quantity,p_unit,p_fed_at,0,coalesce(p_observations,''),
  'MANUAL_UNCOSTED',case when p_batch_id is null then 'UNALLOCATED' else 'EXPLICIT_BATCH' end,
  p_batch_id,null,null,live_count,auth.uid()
 ) returning id into eid;
 return eid;
end $$;
revoke all on function public.record_manual_feeding(uuid,text,text,numeric,text,timestamptz,text,uuid) from public,anon;
grant execute on function public.record_manual_feeding(uuid,text,text,numeric,text,timestamptz,text,uuid) to authenticated;

-- The original eleven-argument receipt RPC remained executable by PUBLIC
-- after the later twelve-argument overload was hardened.
revoke all on function public.receive_feed_lot(text,text,text,text,numeric,text,numeric,numeric,timestamptz,text,text)
 from public,anon;
grant execute on function public.receive_feed_lot(text,text,text,text,numeric,text,numeric,numeric,timestamptz,text,text)
 to authenticated;

-- Costed events must not be allocated to cohorts that had not yet been stocked
-- at the event timestamp. Older batches are still selected using current live
-- counts; full retrospective balance replay remains a separate limitation.
create or replace function public.record_costed_feeding(
 p_pond_id uuid,p_feed_name text,p_feed_type text,p_quantity numeric,p_unit text,
 p_fed_at timestamptz,p_observations text,p_batch_id uuid default null,
 p_formulation text default null,p_pellet_size text default null
)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; normalized text; factor numeric; need_qty numeric; remaining numeric;
 lot record; take_qty numeric; lot_cost numeric; prior_qty numeric; total_cost numeric:=0;
 allocated numeric:=0; batches bigint; total_live bigint; batch_index integer:=0;
 qty_share numeric; qty_allocated numeric:=0; b record; share numeric; last_batch uuid;
begin
 select m.farm_id into fid
 from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'feeding.write') then
  raise exception 'Not authorized' using errcode='42501';
 end if;
 if p_quantity is null or p_quantity<=0 or p_unit is null or p_unit not in ('kg','g','lb','litre') or p_fed_at is null then
  raise exception 'Invalid feeding quantity, unit, or event time' using errcode='22023';
 end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found then raise exception 'Pond not found' using errcode='P0002'; end if;
 normalized:=case when p_unit='litre' then 'litre' else 'kg' end;
 factor:=case p_unit when 'g' then .001 when 'lb' then .45359237 else 1 end;
 need_qty:=p_quantity*factor; remaining:=need_qty;
 if need_qty<>round(need_qty,6) then raise exception 'Quantity exceeds supported inventory precision' using errcode='22023'; end if;
 if p_batch_id is not null and not exists(
  select 1 from public.production_batches
  where id=p_batch_id and farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at
    and live_quantity>0 and not is_closed
 ) then raise exception 'Production batch is unavailable at event time' using errcode='P0002'; end if;

 insert into public.feeding_events(farm_id,pond_id,feed_type,quantity,unit,fed_at,cost,observations,cost_status,allocation_method,batch_id,created_by)
 values(fid,p_pond_id,trim(p_feed_type),p_quantity,p_unit,p_fed_at,0,coalesce(p_observations,''),'FIFO_COSTED',case when p_batch_id is null then 'PROPORTIONAL_LIVE_POPULATION' else 'EXPLICIT_BATCH' end,p_batch_id,auth.uid()) returning id into eid;
 update public.feeding_events set feed_formulation=nullif(trim(p_formulation),''),pellet_size=nullif(trim(p_pellet_size),'' ) where id=eid;

 for lot in
  select * from public.feed_purchase_lots
  where farm_id=fid and feed_name=trim(p_feed_name) and feed_type=trim(p_feed_type)
   and coalesce(formulation,'')=coalesce(nullif(trim(p_formulation),''),'')
   and coalesce(pellet_size,'')=coalesce(nullif(trim(p_pellet_size),''),'')
   and normalized_unit=normalized and quantity_remaining>0 and purchased_at<=p_fed_at
  order by purchased_at,id for update
 loop
  exit when remaining<=0;
  take_qty:=least(remaining,lot.quantity_remaining);
  prior_qty:=lot.quantity_purchased-lot.quantity_remaining;
  lot_cost:=case when take_qty=lot.quantity_remaining
   then round(lot.total_amount,2)-round(prior_qty*lot.unit_cost,2)
   else round((prior_qty+take_qty)*lot.unit_cost,2)-round(prior_qty*lot.unit_cost,2) end;
  update public.feed_purchase_lots set quantity_remaining=quantity_remaining-take_qty where id=lot.id;
  insert into public.feed_consumption_lots(feeding_event_id,lot_id,quantity,cost) values(eid,lot.id,take_qty,lot_cost);
  total_cost:=total_cost+lot_cost;
  remaining:=remaining-take_qty;
 end loop;
 if remaining>0 then raise exception 'Insufficient compatible feed inventory' using errcode='23514'; end if;
 update public.feeding_events set cost=total_cost where id=eid;

 select count(*),coalesce(sum(live_quantity),0) into batches,total_live
 from public.production_batches
 where farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at
  and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id);
 if batches=0 then raise exception 'No eligible live production batch can receive this feed cost' using errcode='23514'; end if;
 for b in
  select id,live_quantity from public.production_batches
  where farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at
   and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id)
  order by stocked_at,id for update
 loop
  batch_index:=batch_index+1;
  last_batch:=b.id;
  qty_share:=case when batch_index=batches then need_qty-qty_allocated else round(need_qty*b.live_quantity/total_live,6) end;
  qty_allocated:=qty_allocated+qty_share;
  if p_batch_id is not null then share:=total_cost;
  else share:=round(total_cost*b.live_quantity/(
   select sum(live_quantity) from public.production_batches
   where farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at
    and live_quantity>0 and not is_closed
  ),2); end if;
  if allocated+share>total_cost then share:=total_cost-allocated; end if;
  allocated:=allocated+share;
  insert into public.feed_cost_allocations(feeding_event_id,batch_id,amount) values(eid,b.id,share);
  insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id)
  values(fid,b.id,'FEED',share,qty_share,'feeding_events',eid,'FIFO feed cost allocated by live population',auth.uid());
  update public.production_batches
  set remaining_cost=remaining_cost+share,
   feed_quantity_kg=feed_quantity_kg+case when normalized='kg' then qty_share else 0 end,
   feed_quantity_litre=feed_quantity_litre+case when normalized='litre' then qty_share else 0 end
  where id=b.id;
 end loop;
 if allocated<>total_cost then
  update public.feed_cost_allocations set amount=amount+(total_cost-allocated) where feeding_event_id=eid and batch_id=last_batch;
  update public.production_cost_ledger set amount=amount+(total_cost-allocated) where source_type='feeding_events' and source_id=eid and batch_id=last_batch;
  update public.production_batches set remaining_cost=remaining_cost+(total_cost-allocated) where id=last_batch;
 end if;
 update public.feeding_events
 set live_population_at_fed=(select coalesce(sum(live_quantity),0)::integer from public.production_batches where farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at and not is_closed),
  cost_per_live_fish=case when (select coalesce(sum(live_quantity),0) from public.production_batches where farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at and not is_closed)>0
   then total_cost/(select sum(live_quantity) from public.production_batches where farm_id=fid and pond_id=p_pond_id and stocked_at<=p_fed_at and not is_closed) end
 where id=eid;
 return eid;
end $$;
revoke all on function public.record_costed_feeding(uuid,text,text,numeric,text,timestamptz,text,uuid,text,text) from public,anon;
grant execute on function public.record_costed_feeding(uuid,text,text,numeric,text,timestamptz,text,uuid,text,text) to authenticated;

create or replace function public.record_costed_mortality(
 p_pond_id uuid,p_species_id uuid,p_quantity integer,p_occurred_at timestamptz,
 p_cause text,p_observations text,p_batch_id uuid default null
)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; available integer; left_count integer; take_count integer;
 b record; loss numeric(14,2); method text; complete_cost boolean:=true;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'mortality.write') then
  raise exception 'Not authorized' using errcode='42501';
 end if;
 if p_occurred_at is null then raise exception 'Mortality event time is required' using errcode='22023'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found or not exists(select 1 from public.fish_species where id=p_species_id and farm_id=fid) then
  raise exception 'Pond or species not found' using errcode='P0002';
 end if;
 select coalesce(sum(live_quantity),0)::integer into available from public.production_batches
 where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id and stocked_at<=p_occurred_at and not is_closed;
 if p_quantity<=0 or p_quantity>available then raise exception 'Mortality exceeds available batch population' using errcode='23514'; end if;
 if p_batch_id is not null and not exists(
  select 1 from public.production_batches where id=p_batch_id and farm_id=fid and pond_id=p_pond_id
   and species_id=p_species_id and stocked_at<=p_occurred_at and live_quantity>=p_quantity and not is_closed
 ) then raise exception 'Batch has insufficient live fish at event time' using errcode='23514'; end if;
 insert into public.mortality_events(farm_id,pond_id,species_id,quantity,occurred_at,suspected_cause,observations,batch_id,created_by)
 values(fid,p_pond_id,p_species_id,p_quantity,p_occurred_at,coalesce(nullif(trim(p_cause),''),'Unknown or undetermined'),coalesce(p_observations,''),p_batch_id,auth.uid()) returning id into eid;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,actor_user_id)
 values(fid,p_pond_id,p_species_id,'MORTALITY',-p_quantity,eid,auth.uid());
 left_count:=p_quantity; method:=case when p_batch_id is null then 'OLDEST_LIVE_COHORT' else 'EXPLICIT_BATCH' end;
 for b in
  select id,live_quantity,remaining_cost,cost_complete from public.production_batches
  where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id and stocked_at<=p_occurred_at
   and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id)
  order by stocked_at,id for update
 loop
  exit when left_count=0;
  take_count:=least(left_count,b.live_quantity);
  if b.cost_complete then loss:=case when take_count=b.live_quantity then b.remaining_cost else round(b.remaining_cost*take_count/b.live_quantity,2) end;
  else loss:=null; complete_cost:=false; end if;
  insert into public.production_event_allocations(farm_id,event_type,event_id,batch_id,quantity,production_cost,allocation_method)
  values(fid,'MORTALITY',eid,b.id,take_count,loss,method);
  if b.cost_complete then
   insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id)
   values(fid,b.id,'MORTALITY_LOSS',loss,take_count,'mortality_events',eid,'Accumulated production cost lost to mortality',auth.uid());
  end if;
  update public.production_batches
  set live_quantity=live_quantity-take_count,mortality_quantity=mortality_quantity+take_count,
   remaining_cost=case when b.cost_complete then greatest(0,remaining_cost-loss) else remaining_cost end,
   is_closed=(live_quantity-take_count=0)
  where id=b.id;
  left_count:=left_count-take_count;
 end loop;
 update public.mortality_events set costing_complete=complete_cost where id=eid;
 return eid;
end $$;
revoke all on function public.record_costed_mortality(uuid,uuid,integer,timestamptz,text,text,uuid) from public,anon;
grant execute on function public.record_costed_mortality(uuid,uuid,integer,timestamptz,text,text,uuid) to authenticated;

create or replace function public.record_costed_harvest(
 p_pond_id uuid,p_species_id uuid,p_quantity integer,p_harvested_at timestamptz,
 p_notes text,p_batch_id uuid default null,p_average_weight_g numeric default null,
 p_total_weight_kg numeric default null,p_selling_price_per_kg numeric default null
)
returns uuid language plpgsql security definer set search_path='' as $$
declare fid uuid; eid uuid; available integer; left_count integer; take_count integer;
 b record; amount numeric(14,2); total_cost numeric(14,2):=0; method text; complete_cost boolean:=true;
begin
 select m.farm_id into fid from public.farm_memberships m join public.farms f on f.id=m.farm_id
 where m.user_id=auth.uid() and m.is_active and f.status='ACTIVE';
 if fid is null or not private.has_farm_permission(fid,'harvest.write') then
  raise exception 'Not authorized' using errcode='42501';
 end if;
 if p_harvested_at is null then raise exception 'Harvest event time is required' using errcode='22023'; end if;
 perform 1 from public.ponds where id=p_pond_id and farm_id=fid for update;
 if not found or not exists(select 1 from public.fish_species where id=p_species_id and farm_id=fid) then
  raise exception 'Pond or species not found' using errcode='P0002';
 end if;
 if p_average_weight_g is not null and p_average_weight_g<=0 or p_total_weight_kg is not null and p_total_weight_kg<=0 then
  raise exception 'Harvest weight must be positive' using errcode='22023';
 end if;
 select coalesce(sum(live_quantity),0)::integer into available from public.production_batches
 where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id and stocked_at<=p_harvested_at and not is_closed;
 if p_quantity<=0 or p_quantity>available then raise exception 'Harvest exceeds available batch population' using errcode='23514'; end if;
 if p_batch_id is not null and not exists(
  select 1 from public.production_batches where id=p_batch_id and farm_id=fid and pond_id=p_pond_id
   and species_id=p_species_id and stocked_at<=p_harvested_at and live_quantity>=p_quantity and not is_closed
 ) then raise exception 'Batch has insufficient live fish at event time' using errcode='23514'; end if;
 insert into public.harvest_events(farm_id,pond_id,species_id,quantity,harvested_at,notes,batch_id,average_fish_weight_g,total_weight_kg,selling_price_per_kg,created_by)
 values(fid,p_pond_id,p_species_id,p_quantity,p_harvested_at,coalesce(p_notes,''),p_batch_id,p_average_weight_g,
  coalesce(p_total_weight_kg,case when p_average_weight_g is not null then p_quantity*p_average_weight_g/1000000 end),
  p_selling_price_per_kg,auth.uid()) returning id into eid;
 insert into public.operational_population_movements(farm_id,pond_id,species_id,movement_type,quantity_delta,source_id,actor_user_id)
 values(fid,p_pond_id,p_species_id,'HARVEST',-p_quantity,eid,auth.uid());
 left_count:=p_quantity; method:=case when p_batch_id is null then 'OLDEST_LIVE_COHORT' else 'EXPLICIT_BATCH' end;
 for b in
  select id,live_quantity,remaining_cost,cost_complete from public.production_batches
  where farm_id=fid and pond_id=p_pond_id and species_id=p_species_id and stocked_at<=p_harvested_at
   and live_quantity>0 and not is_closed and (p_batch_id is null or id=p_batch_id)
  order by stocked_at,id for update
 loop
  exit when left_count=0;
  take_count:=least(left_count,b.live_quantity);
  if b.cost_complete then
   amount:=case when take_count=b.live_quantity then b.remaining_cost else round(b.remaining_cost*take_count/b.live_quantity,2) end;
   total_cost:=total_cost+amount;
  else amount:=null; complete_cost:=false; end if;
  insert into public.production_event_allocations(farm_id,event_type,event_id,batch_id,quantity,production_cost,allocation_method)
  values(fid,'HARVEST',eid,b.id,take_count,amount,method);
  if b.cost_complete then
   insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description,actor_user_id)
   values(fid,b.id,'HARVEST_COST',amount,take_count,'harvest_events',eid,'Accumulated production cost of harvested fish',auth.uid());
  end if;
  update public.production_batches
  set live_quantity=live_quantity-take_count,harvested_quantity=harvested_quantity+take_count,
   harvested_cost=harvested_cost+coalesce(amount,0),
   remaining_cost=case when b.cost_complete then greatest(0,remaining_cost-amount) else remaining_cost end,
   is_closed=(live_quantity-take_count=0)
  where id=b.id;
  left_count:=left_count-take_count;
 end loop;
 update public.harvest_events
 set production_cost=case when complete_cost then total_cost else null end,costing_complete=complete_cost
 where id=eid;
 return eid;
end $$;
revoke all on function public.record_costed_harvest(uuid,uuid,integer,timestamptz,text,uuid,numeric,numeric,numeric) from public,anon;
grant execute on function public.record_costed_harvest(uuid,uuid,integer,timestamptz,text,uuid,numeric,numeric,numeric) to authenticated;

-- Return true only when source evidence affecting this exact cohort is
-- uncosted or has no auditable cohort allocation. Unallocated legacy events
-- remain conservatively associated with every cohort stocked by event time.
create function private.batch_has_unresolved_cost_history(target_batch_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(
  select 1 from public.production_batches b
  where b.id=target_batch_id and (
   exists(
    select 1 from public.feeding_events e
    where e.farm_id=b.farm_id and e.pond_id=b.pond_id
      and e.cost_status<>'FIFO_COSTED'
      and (
       e.batch_id=b.id
       or (e.batch_id is null and b.stocked_at<=e.fed_at and (
        not exists(select 1 from public.feed_cost_allocations x where x.feeding_event_id=e.id)
        or exists(select 1 from public.feed_cost_allocations x where x.feeding_event_id=e.id and x.batch_id=b.id)
       ))
      )
   )
   or exists(
    select 1 from public.feeding_events e
    join public.feed_cost_allocations a on a.feeding_event_id=e.id
    where a.batch_id=b.id and e.farm_id=b.farm_id and e.fed_at<b.stocked_at
   )
   or exists(
    select 1 from public.feeding_events e
    where e.farm_id=b.farm_id and e.pond_id=b.pond_id and e.cost_status='FIFO_COSTED'
      and (e.batch_id=b.id or (e.batch_id is null and b.stocked_at<=e.fed_at))
      and (select coalesce(sum(l.quantity),0) from public.production_cost_ledger l
       where l.source_type='feeding_events' and l.source_id=e.id and l.entry_type='FEED')
       <> case e.unit when 'kg' then e.quantity when 'g' then e.quantity/1000
          when 'lb' then e.quantity*0.45359237 else e.quantity end
   )
   or exists(
    select 1 from public.mortality_events e
    where e.farm_id=b.farm_id and e.pond_id=b.pond_id and e.species_id=b.species_id
      and (
       exists(select 1 from public.production_event_allocations a
        where a.event_type='MORTALITY' and a.event_id=e.id and a.batch_id=b.id
          and (a.production_cost is null or e.occurred_at<b.stocked_at))
       or (e.batch_id=b.id and not exists(select 1 from public.production_event_allocations a where a.event_type='MORTALITY' and a.event_id=e.id and a.batch_id=b.id))
       or (e.batch_id is null and b.stocked_at<=e.occurred_at
        and (not exists(select 1 from public.production_event_allocations a where a.event_type='MORTALITY' and a.event_id=e.id)
         or (select coalesce(sum(a.quantity),0) from public.production_event_allocations a where a.event_type='MORTALITY' and a.event_id=e.id)<>e.quantity))
      )
   )
   or exists(
    select 1 from public.harvest_events e
    where e.farm_id=b.farm_id and e.pond_id=b.pond_id and e.species_id=b.species_id
      and (
       exists(select 1 from public.production_event_allocations a
        where a.event_type='HARVEST' and a.event_id=e.id and a.batch_id=b.id
          and (a.production_cost is null or e.harvested_at<b.stocked_at))
       or (e.batch_id=b.id and not exists(select 1 from public.production_event_allocations a where a.event_type='HARVEST' and a.event_id=e.id and a.batch_id=b.id))
       or (e.batch_id is null and b.stocked_at<=e.harvested_at
        and (not exists(select 1 from public.production_event_allocations a where a.event_type='HARVEST' and a.event_id=e.id)
         or (select coalesce(sum(a.quantity),0) from public.production_event_allocations a where a.event_type='HARVEST' and a.event_id=e.id)<>e.quantity))
      )
   )
   or exists(
    select 1 from public.operational_population_movements m
    where m.farm_id=b.farm_id and m.pond_id=b.pond_id and m.species_id=b.species_id
      and m.movement_type='ADJUSTMENT'
      and (
       exists(select 1 from public.production_population_allocations a
        where a.movement_id=m.id and a.batch_id=b.id and a.allocation_method='UNRESOLVED_ADJUSTMENT')
       or (not exists(select 1 from public.production_population_allocations a where a.movement_id=m.id)
        and b.stocked_at<=m.created_at)
       or (m.movement_type='ADJUSTMENT' and b.stocked_at<=m.created_at
        and exists(select 1 from public.production_population_allocations a where a.movement_id=m.id)
        and (select coalesce(sum(a.quantity_delta),0) from public.production_population_allocations a where a.movement_id=m.id)<>m.quantity_delta)
      )
   )
  )
 );
$$;
revoke all on function private.batch_has_unresolved_cost_history(uuid) from public,anon,authenticated,service_role;

-- Re-evaluate only the derived completeness flag. No source or financial amount
-- is deleted or rewritten. Re-running this migration reaches the same state.
update public.production_batches b
set cost_complete=not private.batch_has_unresolved_cost_history(b.id)
where b.cost_complete is distinct from (not private.batch_has_unresolved_cost_history(b.id));

commit;
