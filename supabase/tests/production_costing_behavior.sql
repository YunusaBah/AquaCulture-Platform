-- End-to-end costing RPC cases for a disposable local Supabase database.
-- These cases were not executable in the current environment (no local Postgres).
begin;
select plan(35);

-- This fixture reads immutable source rows for reconciliation assertions.
-- The temporary grant is rolled back with the fixture transaction.
grant select on public.stocking_events to authenticated;

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values ('a2000000-0000-4000-8000-000000000001','authenticated','authenticated','cost-behavior-owner@example.test','',now(),now(),now());
insert into public.farms(id,name,slug,location)
values ('b2000000-0000-4000-8000-000000000001','Cost Behavior Farm','cost-behavior-farm','Test');
insert into public.farm_memberships(id,farm_id,user_id,role,is_active,permissions)
values ('c2000000-0000-4000-8000-000000000001','b2000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','OWNER',true,'{}');
insert into public.ponds(id,farm_id,name)
values
 ('d2000000-0000-4000-8000-000000000001','b2000000-0000-4000-8000-000000000001','Cost Behavior Pond'),
 ('d2000000-0000-4000-8000-000000000002','b2000000-0000-4000-8000-000000000001','Explicit Manual Pond');
insert into public.fish_species(id,farm_id,common_name)
values ('e2000000-0000-4000-8000-000000000001','b2000000-0000-4000-8000-000000000001','Cost Behavior Species');

set local role authenticated;
select set_config('request.jwt.claim.sub','a2000000-0000-4000-8000-000000000001',true);

select public.record_stocking('d2000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001',30,now()-interval '2 days',null,'test',0);
select public.record_stocking('d2000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001',70,now()-interval '1 day',null,'test',0);
select public.record_stocking('d2000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001',1,now()+interval '1 day',null,'test',0);

select public.receive_feed_lot('Pellet','Floating',null,'Standard',1,'kg',1,10.01,now()-interval '1 minute',null,'FIFO-1',null);
select public.receive_feed_lot('Pellet','Floating',null,'Standard',1000,'g',1,20.00,now(),null,'FIFO-2',null);
select public.record_costed_feeding('d2000000-0000-4000-8000-000000000001','Pellet','Floating',1.5,'kg',now(),'FIFO-TEST-1',null,'Standard',null);

select is((select quantity_remaining from public.feed_purchase_lots where lot_number='FIFO-1'),0::numeric,
 'FIFO consumes the oldest compatible lot first');
select is((select quantity_remaining from public.feed_purchase_lots where lot_number='FIFO-2'),0.5::numeric,
 'gram package is normalized to kilograms and the next lot supplies the remainder');
select is((select cost from public.farm_feeding_events_financial where observations='FIFO-TEST-1'),20.01::numeric,
 'FIFO cost preserves the final lot rounding remainder');
select is((select sum(amount) from public.feed_cost_allocations a join public.farm_feeding_events_financial e on e.id=a.feeding_event_id where e.observations='FIFO-TEST-1'),20.01::numeric,
 'multi-batch allocation conserves total feed cost');
select is((select count(*)::integer from public.feed_cost_allocations a join public.farm_feeding_events_financial e on e.id=a.feeding_event_id where e.observations='FIFO-TEST-1'),2,
 'a batch stocked after the feeding timestamp is excluded from FIFO allocation');
select throws_ok(
 $$select public.record_costed_feeding('d2000000-0000-4000-8000-000000000001','Pellet','Floating',0.1,'kg',now(),'FUTURE-FEED',(select id from public.production_batches where initial_quantity=1), 'Standard',null)$$,
 'P0002',null,'explicit FIFO feeding cannot target a cohort stocked after the event time'
);
select throws_ok(
 $$select public.record_manual_feeding('d2000000-0000-4000-8000-000000000001','Unpriced feed','Floating',1,'kg',now(),'FUTURE-MANUAL',(select id from public.production_batches where initial_quantity=1))$$,
 'P0002',null,'explicit manual feeding cannot target a cohort stocked after the event time'
);
select is((select amount from public.feed_cost_allocations a join public.production_batches b on b.id=a.batch_id join public.farm_feeding_events_financial e on e.id=a.feeding_event_id where e.observations='FIFO-TEST-1' and b.initial_quantity=30),6.00::numeric,
 'first cohort receives its rounded live-population share');
select is((select amount from public.feed_cost_allocations a join public.production_batches b on b.id=a.batch_id join public.farm_feeding_events_financial e on e.id=a.feeding_event_id where e.observations='FIFO-TEST-1' and b.initial_quantity=70),14.01::numeric,
 'last cohort receives the allocation remainder');

select public.receive_feed_lot('Batch feed','Floating',null,'Standard',1,'kg',1,10.00,now(),null,'BATCH-1',null);
select public.record_costed_feeding('d2000000-0000-4000-8000-000000000001','Batch feed','Floating',0.25,'kg',now(),'FIFO-TEST-2',(select id from public.production_batches where initial_quantity=30),'Standard',null);
select is((select count(*)::integer from public.feed_cost_allocations a join public.farm_feeding_events_financial e on e.id=a.feeding_event_id where e.observations='FIFO-TEST-2'),1,
 'explicit batch feeding allocates cost to one selected cohort');

select public.record_production_expense((select id from public.production_batches where initial_quantity=70),'OTHER',5,now(),'EXPENSE-TEST');
select is((select amount from public.production_cost_ledger where entry_type='DIRECT_EXPENSE' and source_type='production_expenses' and source_id=(select id from public.production_expenses where description='EXPENSE-TEST')),5::numeric,
 'production expense is recorded once in the cost ledger');
select public.reverse_production_expense((select id from public.production_expenses where description='EXPENSE-TEST'),null,'Correction test','a3000000-0000-4000-8000-000000000001');
select is((select remaining_cost from public.production_batches where initial_quantity=70),14.01::numeric,
 'expense reversal removes the corrected cost from the open batch');
select is((select amount from public.production_cost_ledger where entry_type='ADJUSTMENT' and source_type='production_expense_corrections'),-5::numeric,
 'expense reversal records one negative adjustment');
select public.reverse_production_expense((select id from public.production_expenses where description='EXPENSE-TEST'),null,'Correction test','a3000000-0000-4000-8000-000000000001');
select is((select count(*)::integer from public.production_expense_corrections where idempotency_key='a3000000-0000-4000-8000-000000000001'),1,
 'repeating an expense reversal request is idempotent');

select public.record_costed_mortality('d2000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001',2,now(),'test','',(select id from public.production_batches where initial_quantity=30));
select public.record_costed_harvest('d2000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001',3,now(),'test',(select id from public.production_batches where initial_quantity=70),null,null,null);
select is((select remaining_cost from public.production_batches where initial_quantity=30),7.93::numeric,
 'mortality removes rounded per-fish accumulated cost from the explicit cohort');
select is((select remaining_cost from public.production_batches where initial_quantity=70),13.41::numeric,
 'harvest removes rounded per-fish accumulated cost from the explicit cohort');
select throws_ok(
 $$select public.record_costed_mortality('d2000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001',1,now(),'test','',(select id from public.production_batches where initial_quantity=1))$$,
 '23514',null,'mortality cannot target a cohort stocked after the event time'
);
select throws_ok(
 $$select public.record_costed_harvest('d2000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001',1,now(),'test',(select id from public.production_batches where initial_quantity=1),null,null,null)$$,
 '23514',null,'harvest cannot target a cohort stocked after the event time'
);

select public.record_stocking('d2000000-0000-4000-8000-000000000002','e2000000-0000-4000-8000-000000000001',8,now()-interval '2 days',null,'test',0);
select public.record_stocking('d2000000-0000-4000-8000-000000000002','e2000000-0000-4000-8000-000000000001',8,now()-interval '1 day',null,'test',0);
select public.record_manual_feeding('d2000000-0000-4000-8000-000000000002','Unpriced feed','Floating',1,'kg',now(),'EXPLICIT-UNCOSTED-TEST',(select id from public.production_batches where pond_id='d2000000-0000-4000-8000-000000000002' and initial_quantity=8 order by stocked_at asc limit 1));
select is((select count(*)::integer from public.production_batches where pond_id='d2000000-0000-4000-8000-000000000002' and not cost_complete),1,
 'explicit uncosted manual feeding marks only the selected cohort incomplete');
select is((select cost_complete from public.production_batches where pond_id='d2000000-0000-4000-8000-000000000002' and initial_quantity=8 order by stocked_at desc limit 1),true,
 'an explicitly uncosted event does not mark the sibling cohort incomplete');

select public.record_manual_feeding('d2000000-0000-4000-8000-000000000001','Unpriced feed','Floating',1,'kg',now(),'UNCOSTED-TEST',null);
select is((select count(*)::integer from public.production_batches where pond_id='d2000000-0000-4000-8000-000000000001' and not cost_complete),2,
 'manual uncosted feeding marks every eligible live cohort incomplete');
select is((select count(*)::integer from public.farm_feeding_events_financial where observations='UNCOSTED-TEST' and cost_status='MANUAL_UNCOSTED'),1,
 'manual feeding is retained and explicitly marked uncosted');
select is((select sum(live_quantity)::integer from public.production_batches where pond_id='d2000000-0000-4000-8000-000000000001'),96,
 'population movement reconciliation preserves the expected live population');

create temporary table fish_transfer_fixture as
select id source_batch_id,remaining_cost before_cost,
 (select count(*) from public.stocking_events) stocking_count
from public.production_batches where pond_id='d2000000-0000-4000-8000-000000000001' and initial_quantity=30;
create temporary table fish_transfer_result as
select public.record_fish_transfer(
 'd2000000-0000-4000-8000-000000000001',
 (select source_batch_id from fish_transfer_fixture),
 'd2000000-0000-4000-8000-000000000002',
 5,1,now(),'Pond maintenance','Move fish after pond maintenance'
) transfer_id;

select is((select quantity_received from public.fish_transfers where id=(select transfer_id from fish_transfer_result)),4,
 'transfer records the actual quantity received after transport losses');
select is((select live_quantity from public.production_batches where id=(select source_batch_id from fish_transfer_fixture)),23,
 'source cohort is reduced by the full quantity sent');
select is((select live_quantity from public.production_batches where parent_batch_id=(select source_batch_id from fish_transfer_fixture) and cohort_type='TRANSFER'),4,
 'destination pond receives a distinct transfer cohort');
select is((select origin_batch_id from public.production_batches where parent_batch_id=(select source_batch_id from fish_transfer_fixture)),(select source_batch_id from fish_transfer_fixture),
 'destination cohort retains original stocking lineage');
select is((select sum(quantity_delta)::integer from public.operational_population_movements where source_id=(select transfer_id from fish_transfer_result) and movement_type='TRANSFER_OUT'),-5,
 'source population ledger records all fish sent exactly once');
select is((select sum(quantity_delta)::integer from public.operational_population_movements where source_id=(select transfer_id from fish_transfer_result) and movement_type='TRANSFER_IN'),4,
 'destination population ledger records only fish received');
select is((select count(*)::integer from public.stocking_events),(select stocking_count::integer from fish_transfer_fixture),
 'a fish transfer never creates a new stocking event');
select ok(abs(
 (select remaining_cost from public.production_batches where id=(select source_batch_id from fish_transfer_fixture))
 +(select remaining_cost from public.production_batches where parent_batch_id=(select source_batch_id from fish_transfer_fixture))
 +(select transport_loss_cost from public.fish_transfers where id=(select transfer_id from fish_transfer_result))
 -(select before_cost from fish_transfer_fixture)
 )<0.011,'source, destination and transport-loss costs reconcile to the pre-transfer balance');

select public.record_stocking('d2000000-0000-4000-8000-000000000002','e2000000-0000-4000-8000-000000000001',4,now(),null,'transfer-cost-test',10);
create temporary table cost_transfer_fixture as
select id source_batch_id from public.production_batches
where stocking_event_id=(select id from public.stocking_events where supplier='transfer-cost-test');
create temporary table cost_transfer_result as
select public.record_fish_transfer(
 'd2000000-0000-4000-8000-000000000002',
 (select source_batch_id from cost_transfer_fixture),
 'd2000000-0000-4000-8000-000000000001',
 2,0,now(),'Fish grading','Cost transfer reconciliation'
) transfer_id;
select is((select cost_variance from public.production_batch_reconciliation where batch_id=(select source_batch_id from cost_transfer_fixture)),0::numeric,
 'source cohort reconciliation accounts for transfer-out cost');
select is((select cost_variance from public.production_batch_reconciliation where batch_id=(select destination_batch_id from public.fish_transfers where id=(select transfer_id from cost_transfer_result))),0::numeric,
 'destination cohort reconciliation accounts for carried-in cost');
select is((select count(*)::integer from public.production_cost_ledger where source_type='fish_transfers' and source_id=(select transfer_id from cost_transfer_result) and entry_type='TRANSFER_OUT'),1,
 'transfer-out cost is recorded once in the source ledger');
select is((select count(*)::integer from public.production_cost_ledger where source_type='fish_transfers' and source_id=(select transfer_id from cost_transfer_result) and entry_type='TRANSFER_IN'),1,
 'transfer-in cost is recorded once in the destination ledger');

select * from finish();
rollback;
