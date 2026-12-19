-- Cohort-scoping cases for the historical completeness correction.
-- Run only inside a disposable local Supabase database.
begin;
select plan(32);

insert into public.farms(id,name,slug,location)
values ('b3000000-0000-4000-8000-000000000001','Completeness Test Farm','completeness-test-farm','Test');
insert into public.ponds(id,farm_id,name) values
 ('d3000000-0000-4000-8000-000000000001','b3000000-0000-4000-8000-000000000001','Explicit feed pond'),
 ('d3000000-0000-4000-8000-000000000002','b3000000-0000-4000-8000-000000000001','Mortality pond'),
 ('d3000000-0000-4000-8000-000000000003','b3000000-0000-4000-8000-000000000001','Harvest pond'),
 ('d3000000-0000-4000-8000-000000000004','b3000000-0000-4000-8000-000000000001','Adjustment pond'),
 ('d3000000-0000-4000-8000-000000000005','b3000000-0000-4000-8000-000000000001','Legacy event pond'),
 ('d3000000-0000-4000-8000-000000000006','b3000000-0000-4000-8000-000000000001','Legacy feed pond');
insert into public.fish_species(id,farm_id,common_name) values
 ('e3000000-0000-4000-8000-000000000001','b3000000-0000-4000-8000-000000000001','Species One'),
 ('e3000000-0000-4000-8000-000000000002','b3000000-0000-4000-8000-000000000001','Species Two');

-- Each pair shares a pond and species so an event allocation can be checked
-- against both the affected and unaffected cohort.
insert into public.stocking_events(id,farm_id,pond_id,species_id,quantity,stocked_at,purchase_cost)
values
 ('f3000000-0000-4000-8000-000000000001','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000001','e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10),
 ('f3000000-0000-4000-8000-000000000002','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000001','e3000000-0000-4000-8000-000000000001',10,now()-interval '8 days',10),
 ('f3000000-0000-4000-8000-000000000003','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000002','e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10),
 ('f3000000-0000-4000-8000-000000000004','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000002','e3000000-0000-4000-8000-000000000001',10,now()-interval '8 days',10),
 ('f3000000-0000-4000-8000-000000000005','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000003','e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10),
 ('f3000000-0000-4000-8000-000000000006','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000003','e3000000-0000-4000-8000-000000000001',10,now()-interval '8 days',10),
 ('f3000000-0000-4000-8000-000000000007','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000004','e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10),
 ('f3000000-0000-4000-8000-000000000008','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000004','e3000000-0000-4000-8000-000000000001',10,now()-interval '8 days',10),
 ('f3000000-0000-4000-8000-000000000009','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000005','e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10),
 ('f3000000-0000-4000-8000-000000000010','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000005','e3000000-0000-4000-8000-000000000002',10,now()-interval '10 days',10),
 ('f3000000-0000-4000-8000-000000000011','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000005','e3000000-0000-4000-8000-000000000001',10,now()-interval '2 days',10),
 ('f3000000-0000-4000-8000-000000000012','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000006','e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10),
 ('f3000000-0000-4000-8000-000000000013','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000006','e3000000-0000-4000-8000-000000000001',10,now()-interval '2 days',10),
 ('f3000000-0000-4000-8000-000000000014','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000001','e3000000-0000-4000-8000-000000000001',10,now()-interval '3 days',10);

-- Eight explicit-event cases use paired cohorts. The event names the first
-- cohort; the second cohort is a control and is also the deliberately wrong
-- allocation recipient in the two wrong-batch cases.
insert into public.stocking_events(id,farm_id,pond_id,species_id,quantity,stocked_at,purchase_cost)
select ('f3000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,
 'b3000000-0000-4000-8000-000000000001',
 case when n between 15 and 22 then 'd3000000-0000-4000-8000-000000000002'::uuid
      else 'd3000000-0000-4000-8000-000000000003'::uuid end,
 'e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10
from generate_series(15,30) n;
insert into public.stocking_events(id,farm_id,pond_id,species_id,quantity,stocked_at,purchase_cost)
values
 ('f3000000-0000-4000-8000-000000000031','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000002','e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10),
 ('f3000000-0000-4000-8000-000000000032','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000002','e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10),
 ('f3000000-0000-4000-8000-000000000033','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000003','e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10),
 ('f3000000-0000-4000-8000-000000000034','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000003','e3000000-0000-4000-8000-000000000001',10,now()-interval '10 days',10);
update public.production_batches set remaining_cost=77.77
where stocking_event_id='f3000000-0000-4000-8000-000000000015';
update public.production_batches set remaining_cost=88.88
where stocking_event_id='f3000000-0000-4000-8000-000000000023';

insert into public.mortality_events(id,farm_id,pond_id,species_id,quantity,occurred_at,batch_id,costing_complete)
select v.event_id,'b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000002',
 'e3000000-0000-4000-8000-000000000001',10,now()-interval '1 day',b.id,false
from (values
 ('a4000000-0000-4000-8000-000000000010'::uuid,15),
 ('a4000000-0000-4000-8000-000000000011'::uuid,17),
 ('a4000000-0000-4000-8000-000000000012'::uuid,19),
 ('a4000000-0000-4000-8000-000000000013'::uuid,21),
 ('a4000000-0000-4000-8000-000000000018'::uuid,31)
) v(event_id,stock_n)
join public.production_batches b on b.stocking_event_id=('f3000000-0000-4000-8000-'||lpad(v.stock_n::text,12,'0'))::uuid;

insert into public.harvest_events(id,farm_id,pond_id,species_id,quantity,harvested_at,batch_id,production_cost,costing_complete)
select v.event_id,'b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000003',
 'e3000000-0000-4000-8000-000000000001',10,now()-interval '1 day',b.id,4.25,false
from (values
 ('a4000000-0000-4000-8000-000000000014'::uuid,23),
 ('a4000000-0000-4000-8000-000000000015'::uuid,25),
 ('a4000000-0000-4000-8000-000000000016'::uuid,27),
 ('a4000000-0000-4000-8000-000000000017'::uuid,29),
 ('a4000000-0000-4000-8000-000000000019'::uuid,33)
) v(event_id,stock_n)
join public.production_batches b on b.stocking_event_id=('f3000000-0000-4000-8000-'||lpad(v.stock_n::text,12,'0'))::uuid;

-- Complete, partial, excessive, and wrong-batch allocations for each event
-- family. Allocated financial amounts are deliberately non-null and preserved.
insert into public.production_event_allocations(farm_id,event_type,event_id,batch_id,quantity,production_cost,allocation_method)
select 'b3000000-0000-4000-8000-000000000001',v.event_type,v.event_id,allocated.id,v.quantity,v.amount,'EXPLICIT_BATCH'
from (values
 ('MORTALITY','a4000000-0000-4000-8000-000000000010'::uuid,15,15,10,1.00::numeric),
 ('MORTALITY','a4000000-0000-4000-8000-000000000011'::uuid,17,17,5,1.00::numeric),
 ('MORTALITY','a4000000-0000-4000-8000-000000000012'::uuid,19,19,12,1.00::numeric),
 ('MORTALITY','a4000000-0000-4000-8000-000000000013'::uuid,21,22,10,1.00::numeric),
 ('HARVEST','a4000000-0000-4000-8000-000000000014'::uuid,23,23,10,1.00::numeric),
 ('HARVEST','a4000000-0000-4000-8000-000000000015'::uuid,25,25,5,1.00::numeric),
 ('HARVEST','a4000000-0000-4000-8000-000000000016'::uuid,27,27,12,1.00::numeric),
 ('HARVEST','a4000000-0000-4000-8000-000000000017'::uuid,29,30,10,1.00::numeric)
) v(event_type,event_id,named_stock_n,allocation_stock_n,quantity,amount)
join public.production_batches allocated
 on allocated.stocking_event_id=('f3000000-0000-4000-8000-'||lpad(v.allocation_stock_n::text,12,'0'))::uuid;

-- Explicit uncosted feed only concerns the first named cohort.
insert into public.feeding_events(id,farm_id,pond_id,feed_type,quantity,unit,fed_at,cost,observations,cost_status,allocation_method,batch_id)
select 'a4000000-0000-4000-8000-000000000001','b3000000-0000-4000-8000-000000000001',
 'd3000000-0000-4000-8000-000000000001','Manual test feed',1,'kg',now()-interval '5 days',0,
 'explicit legacy feed','MANUAL_UNCOSTED','EXPLICIT_BATCH',id
from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000001';

-- A legacy costed feed allocation recorded before this cohort's stocking date
-- is invalid chronology and must not remain labeled complete.
insert into public.feeding_events(id,farm_id,pond_id,feed_type,quantity,unit,fed_at,cost,observations,cost_status,allocation_method)
values ('a4000000-0000-4000-8000-000000000007','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000001','Pellet',1,'kg',now()-interval '5 days',5,'pre-stock allocated feed','FIFO_COSTED','PROPORTIONAL_LIVE_POPULATION');
insert into public.feed_cost_allocations(feeding_event_id,batch_id,amount)
select 'a4000000-0000-4000-8000-000000000007',id,5
from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000014';
insert into public.production_cost_ledger(farm_id,batch_id,entry_type,amount,quantity,source_type,source_id,description)
select 'b3000000-0000-4000-8000-000000000001',id,'FEED',5,1,'feeding_events',
 'a4000000-0000-4000-8000-000000000007','Pre-stock feed allocation test'
from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000014';

-- Costed event allocation rows identify the exact affected batch, even when
-- the event itself has no explicit batch_id. Null allocation cost is unresolved.
insert into public.mortality_events(id,farm_id,pond_id,species_id,quantity,occurred_at,costing_complete)
values ('a4000000-0000-4000-8000-000000000002','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000002','e3000000-0000-4000-8000-000000000001',1,now()-interval '1 day',false);
insert into public.production_event_allocations(farm_id,event_type,event_id,batch_id,quantity,production_cost,allocation_method)
select 'b3000000-0000-4000-8000-000000000001','MORTALITY','a4000000-0000-4000-8000-000000000002',id,1,null,'OLDEST_LIVE_COHORT'
from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000003';
update public.production_batches set live_quantity=0,is_closed=true
where stocking_event_id='f3000000-0000-4000-8000-000000000003';

insert into public.harvest_events(id,farm_id,pond_id,species_id,quantity,harvested_at,costing_complete)
values ('a4000000-0000-4000-8000-000000000003','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000003','e3000000-0000-4000-8000-000000000001',1,now()-interval '1 day',false);
insert into public.production_event_allocations(farm_id,event_type,event_id,batch_id,quantity,production_cost,allocation_method)
select 'b3000000-0000-4000-8000-000000000001','HARVEST','a4000000-0000-4000-8000-000000000003',id,1,null,'OLDEST_LIVE_COHORT'
from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000005';

-- An adjustment allocation records the exact cohort whose population and cost
-- completeness were affected by the population reconciliation trigger.
insert into public.operational_population_movements(id,farm_id,pond_id,species_id,movement_type,quantity_delta,source_id)
values ('a4000000-0000-4000-8000-000000000004','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000004','e3000000-0000-4000-8000-000000000001','ADJUSTMENT',-1,'a5000000-0000-4000-8000-000000000001');

-- Legacy unallocated mortality is conservatively associated with matching
-- species cohorts already stocked at the event time, not future cohorts.
insert into public.mortality_events(id,farm_id,pond_id,species_id,quantity,occurred_at,costing_complete)
values ('a4000000-0000-4000-8000-000000000005','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000005','e3000000-0000-4000-8000-000000000001',1,now()-interval '5 days',true);

-- Legacy unallocated feed affects older pond cohorts, including different
-- species because the operational feed record is pond-level.
insert into public.feeding_events(id,farm_id,pond_id,feed_type,quantity,unit,fed_at,cost,observations,cost_status,allocation_method)
values ('a4000000-0000-4000-8000-000000000006','b3000000-0000-4000-8000-000000000001','d3000000-0000-4000-8000-000000000006','Manual test feed',1,'kg',now()-interval '5 days',0,'unallocated legacy feed','MANUAL_UNCOSTED','UNALLOCATED');

-- Simulate the correction's idempotent recomputation against existing rows.
update public.production_batches b
set cost_complete=not private.batch_has_unresolved_cost_history(b.id);
update public.production_batches b
set remaining_cost=123.45,cost_complete=false
where stocking_event_id='f3000000-0000-4000-8000-000000000001';
update public.production_batches b
set cost_complete=not private.batch_has_unresolved_cost_history(b.id);

select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000001'),false,
 'explicit uncosted feeding marks its named cohort incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000002'),true,
 'explicit feeding does not mark a same-pond sibling cohort incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000003'),false,
 'closed cohort with unresolved mortality allocation remains incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000004'),true,
 'mortality allocation does not mark an unallocated sibling cohort incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000005'),false,
 'unresolved harvest allocation marks the allocated cohort incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000006'),true,
 'harvest allocation does not mark an unallocated sibling cohort incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000007'),false,
 'unresolved population adjustment marks the affected cohort incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000008'),true,
 'population adjustment does not mark an unaffected sibling cohort incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000009'),false,
 'unallocated legacy mortality remains conservatively incomplete for older matching cohorts');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000010'),true,
 'mortality history for another species does not affect this cohort');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000011'),true,
 'an event dated before stocking does not affect a later cohort');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000014'),false,
 'a cost allocation dated before the cohort stocking time is marked unresolved');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000012'),false,
 'unallocated pond-level feed marks older cohorts incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000013'),true,
 'unallocated feed before stocking does not affect a later cohort');
select is((select remaining_cost from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000001'),123.45::numeric,
 'completeness reconciliation preserves recorded financial amounts');
select ok(not has_function_privilege('authenticated','private.batch_has_unresolved_cost_history(uuid)','execute'),
 'internal completeness classifier is not executable by authenticated API users');
select ok(not has_function_privilege('anon','private.batch_has_unresolved_cost_history(uuid)','execute'),
 'internal completeness classifier is not executable by anonymous users');

select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000015'),true,
 'explicit mortality with complete allocation remains complete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000017'),false,
 'explicit mortality with partial allocation is incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000019'),false,
 'explicit mortality with excessive allocation is incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000021'),false,
 'explicit mortality allocated to another batch is incomplete for its named batch');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000031'),false,
 'explicit mortality with no allocation is incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000023'),true,
 'explicit harvest with complete allocation remains complete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000025'),false,
 'explicit harvest with partial allocation is incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000027'),false,
 'explicit harvest with excessive allocation is incomplete');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000029'),false,
 'explicit harvest allocated to another batch is incomplete for its named batch');
select is((select cost_complete from public.production_batches where stocking_event_id='f3000000-0000-4000-8000-000000000033'),false,
 'explicit harvest with no allocation is incomplete');
select is((select count(*) from public.production_batches where stocking_event_id in (
 'f3000000-0000-4000-8000-000000000018','f3000000-0000-4000-8000-000000000020',
 'f3000000-0000-4000-8000-000000000022','f3000000-0000-4000-8000-000000000026',
 'f3000000-0000-4000-8000-000000000028','f3000000-0000-4000-8000-000000000030',
 'f3000000-0000-4000-8000-000000000032','f3000000-0000-4000-8000-000000000034') and cost_complete),8::bigint,
 'partial, excessive, and wrong-batch allocations do not mark unrelated cohorts incomplete');
select is((select count(*) from public.production_batches where stocking_event_id in (
 'f3000000-0000-4000-8000-000000000015','f3000000-0000-4000-8000-000000000023')
 and remaining_cost in (77.77,88.88)),2::bigint,
 'mortality and harvest reconciliation preserve existing batch financial amounts');
select is((select count(*) from public.harvest_events where id in (
 'a4000000-0000-4000-8000-000000000014','a4000000-0000-4000-8000-000000000015',
 'a4000000-0000-4000-8000-000000000016','a4000000-0000-4000-8000-000000000017') and production_cost=4.25),4::bigint,
 'harvest event financial amounts remain unchanged by classification');

-- Re-running the classifier is stable for both affected and control cohorts.
update public.production_batches b set cost_complete=not private.batch_has_unresolved_cost_history(b.id);
update public.production_batches b set cost_complete=not private.batch_has_unresolved_cost_history(b.id);
select is((select count(*) from public.production_batches where stocking_event_id in (
 'f3000000-0000-4000-8000-000000000017','f3000000-0000-4000-8000-000000000019',
 'f3000000-0000-4000-8000-000000000021','f3000000-0000-4000-8000-000000000025',
 'f3000000-0000-4000-8000-000000000027','f3000000-0000-4000-8000-000000000029',
 'f3000000-0000-4000-8000-000000000031','f3000000-0000-4000-8000-000000000033') and not cost_complete),8::bigint,
 'repeated classification consistently leaves all eight incomplete named cohorts incomplete');
select is((select count(*) from public.production_batches where stocking_event_id in (
 'f3000000-0000-4000-8000-000000000018','f3000000-0000-4000-8000-000000000020',
 'f3000000-0000-4000-8000-000000000022','f3000000-0000-4000-8000-000000000026',
 'f3000000-0000-4000-8000-000000000028','f3000000-0000-4000-8000-000000000030',
 'f3000000-0000-4000-8000-000000000032','f3000000-0000-4000-8000-000000000034') and cost_complete),8::bigint,
 'repeated classification consistently preserves all eight unrelated cohorts');

select * from finish();
rollback;
