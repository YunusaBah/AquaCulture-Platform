begin;

-- Explicit mortality and harvest events are trustworthy only when every
-- allocation belongs to the named cohort and their total equals the source
-- event quantity. Unallocated events retain the conservative legacy rules.
create or replace function private.batch_has_unresolved_cost_history(target_batch_id uuid)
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
       (e.batch_id=b.id and (
        exists(select 1 from public.production_event_allocations a
         where a.event_type='MORTALITY' and a.event_id=e.id and a.batch_id=b.id
           and (a.production_cost is null or e.occurred_at<b.stocked_at))
        or not exists(select 1 from public.production_event_allocations a
         where a.event_type='MORTALITY' and a.event_id=e.id and a.batch_id=b.id)
        or exists(select 1 from public.production_event_allocations a
         where a.event_type='MORTALITY' and a.event_id=e.id and a.batch_id<>b.id)
        or (select coalesce(sum(a.quantity),0) from public.production_event_allocations a
         where a.event_type='MORTALITY' and a.event_id=e.id)<>e.quantity
        or (select coalesce(sum(a.quantity),0) from public.production_event_allocations a
         where a.event_type='MORTALITY' and a.event_id=e.id and a.batch_id=b.id)<>e.quantity
       ))
       or (exists(select 1 from public.production_event_allocations a
        where a.event_type='MORTALITY' and a.event_id=e.id and a.batch_id=b.id
          and (a.production_cost is null or e.occurred_at<b.stocked_at))
        and (e.batch_id is null or e.batch_id=b.id))
       or (e.batch_id is null and b.stocked_at<=e.occurred_at
        and (not exists(select 1 from public.production_event_allocations a where a.event_type='MORTALITY' and a.event_id=e.id)
         or (select coalesce(sum(a.quantity),0) from public.production_event_allocations a where a.event_type='MORTALITY' and a.event_id=e.id)<>e.quantity))
      )
   )
   or exists(
    select 1 from public.harvest_events e
    where e.farm_id=b.farm_id and e.pond_id=b.pond_id and e.species_id=b.species_id
      and (
       (e.batch_id=b.id and (
        exists(select 1 from public.production_event_allocations a
         where a.event_type='HARVEST' and a.event_id=e.id and a.batch_id=b.id
           and (a.production_cost is null or e.harvested_at<b.stocked_at))
        or not exists(select 1 from public.production_event_allocations a
         where a.event_type='HARVEST' and a.event_id=e.id and a.batch_id=b.id)
        or exists(select 1 from public.production_event_allocations a
         where a.event_type='HARVEST' and a.event_id=e.id and a.batch_id<>b.id)
        or (select coalesce(sum(a.quantity),0) from public.production_event_allocations a
         where a.event_type='HARVEST' and a.event_id=e.id)<>e.quantity
        or (select coalesce(sum(a.quantity),0) from public.production_event_allocations a
         where a.event_type='HARVEST' and a.event_id=e.id and a.batch_id=b.id)<>e.quantity
       ))
       or (exists(select 1 from public.production_event_allocations a
        where a.event_type='HARVEST' and a.event_id=e.id and a.batch_id=b.id
          and (a.production_cost is null or e.harvested_at<b.stocked_at))
        and (e.batch_id is null or e.batch_id=b.id))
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

-- Recompute only the derived flag. Source rows and recorded financial amounts
-- are preserved; repeated execution reaches the same result.
update public.production_batches b
set cost_complete=not private.batch_has_unresolved_cost_history(b.id)
where b.cost_complete is distinct from (not private.batch_has_unresolved_cost_history(b.id));

commit;
