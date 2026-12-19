-- Historical operational events were not allocated to batch cost ledgers by
-- the original backfill. Preserve their data and amounts, but do not report
-- affected cohort costs as complete until they are reconciled explicitly.
begin;

update public.production_batches b
set cost_complete=false
where b.cost_complete and (
 exists(
  select 1 from public.feeding_events e
  where e.farm_id=b.farm_id and e.pond_id=b.pond_id
   and e.fed_at>=b.stocked_at and e.cost_status<>'FIFO_COSTED'
 )
 or exists(
  select 1 from public.mortality_events e
  where e.farm_id=b.farm_id and e.pond_id=b.pond_id and e.species_id=b.species_id
   and e.occurred_at>=b.stocked_at and e.batch_id is null
 )
 or exists(
  select 1 from public.harvest_events e
  where e.farm_id=b.farm_id and e.pond_id=b.pond_id and e.species_id=b.species_id
   and e.harvested_at>=b.stocked_at and e.batch_id is null
 )
 or exists(
  select 1 from public.operational_population_movements m
  where m.farm_id=b.farm_id and m.pond_id=b.pond_id and m.species_id=b.species_id
   and m.movement_type='ADJUSTMENT' and m.created_at>=b.stocked_at
   and not exists(
    select 1 from public.production_population_allocations a
    where a.movement_id=m.id and a.batch_id=b.id
   )
 )
);

commit;
