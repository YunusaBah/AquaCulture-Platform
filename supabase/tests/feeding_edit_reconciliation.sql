-- A disposable farm fixture verifies edits restore and re-consume exact
-- product lots while preserving the event and batch association.
begin;
select plan(13);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values('aa300000-0000-4000-8000-000000000001','authenticated','authenticated','feed-edit@example.test','',now(),now(),now());
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values('aa300000-0000-4000-8000-000000000002','authenticated','authenticated','other-farm@example.test','',now(),now(),now());
insert into public.farms(id,name,slug,location) values('bb300000-0000-4000-8000-000000000001','Feed Edit Farm','feed-edit-farm','Test');
insert into public.farms(id,name,slug,location) values('bb300000-0000-4000-8000-000000000002','Other Farm','other-farm','Test');
insert into public.farm_memberships(id,farm_id,user_id,role,is_active,permissions)
values('cc300000-0000-4000-8000-000000000001','bb300000-0000-4000-8000-000000000001','aa300000-0000-4000-8000-000000000001','OWNER',true,'{}');
insert into public.farm_memberships(id,farm_id,user_id,role,is_active,permissions)
values('cc300000-0000-4000-8000-000000000002','bb300000-0000-4000-8000-000000000002','aa300000-0000-4000-8000-000000000002','OWNER',true,'{}');
insert into public.ponds(id,farm_id,name) values('dd300000-0000-4000-8000-000000000001','bb300000-0000-4000-8000-000000000001','Feed Edit Pond');
insert into public.fish_species(id,farm_id,common_name) values('ee300000-0000-4000-8000-000000000001','bb300000-0000-4000-8000-000000000001','Feed Edit Fish');

-- The fixture inspects immutable event fields directly after confirming the
-- RPC behavior. This grant is rolled back with the test transaction.
grant select on public.feeding_events to authenticated;
set local role authenticated;
select set_config('request.jwt.claim.sub','aa300000-0000-4000-8000-000000000001',true);
select public.record_stocking('dd300000-0000-4000-8000-000000000001','ee300000-0000-4000-8000-000000000001',100,now()-interval '1 day',null,'test',0);
select public.receive_feed_lot('Same Feed','Floating','Brand A','Standard',1,'kg',1,10,now()-interval '1 hour',null,'EDIT-A','4mm');
select public.receive_feed_lot('Same Feed','Floating','Brand B','Standard',1,'kg',1,20,now()-interval '1 hour',null,'EDIT-B','4mm');

create temporary table edit_fixture(event_id uuid,batch_id uuid,lot_a uuid,lot_b uuid);
insert into edit_fixture
select public.record_daily_feeding('dd300000-0000-4000-8000-000000000001',
  (select id from public.feed_purchase_lots where lot_number='EDIT-A'),100,now(),'Normal'),
  (select id from public.production_batches where pond_id='dd300000-0000-4000-8000-000000000001'),
  (select id from public.feed_purchase_lots where lot_number='EDIT-A'),
  (select id from public.feed_purchase_lots where lot_number='EDIT-B');

select is((select quantity_remaining from public.feed_purchase_lots where lot_number='EDIT-A'),0.9::numeric,'initial daily feeding consumes its exact product');
select is((select quantity_remaining from public.feed_purchase_lots where lot_number='EDIT-B'),1::numeric,'similar product from another brand is untouched');
select is(public.edit_daily_feeding((select event_id from edit_fixture),(select lot_b from edit_fixture),200,now(),'High'),(select event_id from edit_fixture),'edit preserves the original feeding event identity');
select is((select quantity_remaining from public.feed_purchase_lots where lot_number='EDIT-A'),1::numeric,'edit restores the prior lot allocation');
select is((select quantity_remaining from public.feed_purchase_lots where lot_number='EDIT-B'),0.8::numeric,'edit consumes the corrected exact product FIFO');
select is((select quantity from public.feeding_events where id=(select event_id from edit_fixture)),200::numeric,'edit stores corrected gram quantity');
select is((select batch_id from public.feed_cost_allocations where feeding_event_id=(select event_id from edit_fixture)),(select batch_id from edit_fixture),'edit keeps the original batch association');
select is((select observations from public.feeding_events where id=(select event_id from edit_fixture)),'High','edit stores corrected observation');
select is((select sum(amount) from public.feed_cost_allocations where feeding_event_id=(select event_id from edit_fixture)),4::numeric,'batch feed cost is reconciled to the replacement product');
select is((select count(*)::integer from public.feeding_event_edits where feeding_event_id=(select event_id from edit_fixture) and edited_by=auth.uid()),1,'edit writes an attributable immutable revision');
select throws_ok($$select public.edit_daily_feeding((select event_id from edit_fixture),(select lot_b from edit_fixture),5000,now(),'Low')$$,'23514',null,'insufficient stock rejects an edit without a partial reversal');
select is((select quantity_remaining from public.feed_purchase_lots where lot_number='EDIT-B'),0.8::numeric,'failed edit leaves inventory unchanged');
select set_config('request.jwt.claim.sub','aa300000-0000-4000-8000-000000000002',true);
select throws_ok($$select public.edit_daily_feeding((select event_id from edit_fixture),(select lot_b from edit_fixture),300,now(),'Low')$$,'P0002',null,'another farm cannot edit this feeding event');

select * from finish();
rollback;
