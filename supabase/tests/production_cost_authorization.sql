-- Financial report authorization regression cases.
-- Run only with `supabase test db` against a disposable local database.
begin;
select plan(15);

-- Isolated identities and farms are rolled back at the end of this test.
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('a1000000-0000-4000-8000-000000000001','authenticated','authenticated','cost-owner-a@example.test','',now(),now(),now()),
 ('a1000000-0000-4000-8000-000000000002','authenticated','authenticated','cost-report-a@example.test','',now(),now(),now()),
 ('a1000000-0000-4000-8000-000000000003','authenticated','authenticated','cost-owner-b@example.test','',now(),now(),now()),
 ('a1000000-0000-4000-8000-000000000004','authenticated','authenticated','cost-finance-manager@example.test','',now(),now(),now()),
 ('a1000000-0000-4000-8000-000000000005','authenticated','authenticated','cost-report-manager@example.test','',now(),now(),now()),
 ('a1000000-0000-4000-8000-000000000006','authenticated','authenticated','cost-no-farm@example.test','',now(),now(),now());

insert into public.farms(id,name,slug,location)
values
 ('b1000000-0000-4000-8000-000000000001','Cost Test Farm A','cost-test-farm-a','Test'),
 ('b1000000-0000-4000-8000-000000000002','Cost Test Farm B','cost-test-farm-b','Test');
insert into public.farm_memberships(id,farm_id,user_id,role,is_active,permissions)
values
 ('c1000000-0000-4000-8000-000000000001','b1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','OWNER',true,'{}'),
 ('c1000000-0000-4000-8000-000000000002','b1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000002','WORKER',true,'{"reports.read":true}'),
 ('c1000000-0000-4000-8000-000000000003','b1000000-0000-4000-8000-000000000002','a1000000-0000-4000-8000-000000000003','OWNER',true,'{}'),
 ('c1000000-0000-4000-8000-000000000004','b1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000004','MANAGER',true,'{"financial_reports.read":true}'),
 ('c1000000-0000-4000-8000-000000000005','b1000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000005','MANAGER',true,'{"reports.read":true}');

insert into public.ponds(id,farm_id,name) values
 ('d1000000-0000-4000-8000-000000000001','b1000000-0000-4000-8000-000000000001','Cost Test Pond A'),
 ('d1000000-0000-4000-8000-000000000002','b1000000-0000-4000-8000-000000000002','Cost Test Pond B');
insert into public.fish_species(id,farm_id,common_name) values
 ('e1000000-0000-4000-8000-000000000001','b1000000-0000-4000-8000-000000000001','Cost Test Species A'),
 ('e1000000-0000-4000-8000-000000000002','b1000000-0000-4000-8000-000000000002','Cost Test Species B');
insert into public.stocking_events(id,farm_id,pond_id,species_id,quantity,stocked_at,purchase_cost)
values
 ('f1000000-0000-4000-8000-000000000001','b1000000-0000-4000-8000-000000000001','d1000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000001',10,now()-interval '1 day',100),
 ('f1000000-0000-4000-8000-000000000002','b1000000-0000-4000-8000-000000000002','d1000000-0000-4000-8000-000000000002','e1000000-0000-4000-8000-000000000002',20,now()-interval '1 day',200);

set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000002',true);
select throws_ok(
 $$select * from public.get_production_cost_period(now()-interval '2 days',now(),'day',null)$$,
 '42501',null,'reports.read alone cannot access production cost reports'
);

select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000001',true);
select is(
 (select sum(amount) from public.get_production_cost_period(now()-interval '2 days',now(),'day',null)),
 100::numeric,'farm owner can access their farm financial reports'
);

-- This manager has a real active membership and only the delegated finance key.
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000004',true);
select is(private.has_farm_permission('b1000000-0000-4000-8000-000000000001','financial_reports.read'),true,
 'delegated finance manager has the finance permission through farm membership');
select is(
 (select sum(amount) from public.get_production_cost_period(now()-interval '2 days',now(),'day',null)),
 100::numeric,'delegated finance manager can retrieve their farm financial report'
);
select throws_ok(
 $$select * from public.get_production_cost_period(now()-interval '2 days',now(),'day','d1000000-0000-4000-8000-000000000002')$$,
 'P0002',null,'delegated finance manager cannot retrieve another farm pond report'
);

select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000005',true);
select throws_ok(
 $$select * from public.get_production_cost_period(now()-interval '2 days',now(),'day',null)$$,
 '42501',null,'manager role and reports.read without finance permission do not authorize financial reports'
);

select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000006',true);
select throws_ok(
 $$select * from public.get_production_cost_period(now()-interval '2 days',now(),'day',null)$$,
 '42501',null,'authenticated user without a farm membership cannot access financial reports'
);

select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000003',true);
select is(private.has_farm_permission('b1000000-0000-4000-8000-000000000001','financial_reports.read'),false,
 'a different farm owner has no permission to read the other farm financial data');
select is(
 (select sum(amount) from public.get_production_cost_period(now()-interval '2 days',now(),'day',null)),
 200::numeric,'financial RPC returns only the caller farm data'
);

reset role;
select ok(not has_function_privilege('anon',
 'public.get_production_cost_period(timestamptz,timestamptz,text,uuid)','execute'),
 'anonymous users cannot execute financial production cost RPC');
select ok(not has_function_privilege('anon',
 'public.receive_feed_lot(text,text,text,text,numeric,text,numeric,numeric,timestamptz,text,text)','execute'),
 'anonymous users cannot execute the legacy feed receipt overload');

select ok(exists(select 1 from pg_policy where polrelid='public.farm_applications'::regclass and polname='farm_applications_client_deny' and pg_get_expr(polqual,polrelid)='false'),'farm applications explicitly deny client roles');
select ok(exists(select 1 from pg_policy where polrelid='public.application_payments'::regclass and polname='application_payments_client_deny' and pg_get_expr(polqual,polrelid)='false'),'application payments explicitly deny client roles');
select ok(not has_table_privilege('anon','public.farm_applications','SELECT') and not has_table_privilege('anon','public.application_payments','SELECT'),'anonymous clients cannot read application or payment records');
select ok(not has_table_privilege('authenticated','public.farm_applications','SELECT') and not has_table_privilege('authenticated','public.application_payments','SELECT'),'signed-in clients cannot read application or payment records');

select * from finish();
rollback;
