-- Contract tests for 202701010001_atomic_onboarding_and_farm_admin.sql.
-- Run only in a disposable local Supabase database with `supabase test db`.
begin;
select plan(43);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('a7000000-0000-4000-8000-000000000001','authenticated','authenticated','audit-admin@example.test','',now(),now(),now()),
 ('a7000000-0000-4000-8000-000000000002','authenticated','authenticated','new-owner@example.test','',now(),now(),now()),
 ('a7000000-0000-4000-8000-000000000003','authenticated','authenticated','new-staff@example.test','',now(),now(),now());

insert into public.farm_applications(id,farm_name,applicant_name,email,phone,location,status)
values
 ('a7100000-0000-4000-8000-000000000001','Atomic Farm','Applicant One','applicant-one@example.test','12345678','Test','PENDING'),
 ('a7100000-0000-4000-8000-000000000002','Second Farm','Applicant Two','applicant-two@example.test','12345678','Test','PAYMENT_REVIEW'),
 ('a7100000-0000-4000-8000-000000000003','Unpaid Farm','Applicant Three','applicant-three@example.test','12345678','Test','PAYMENT_REVIEW'),
 ('a7100000-0000-4000-8000-000000000004','Pending Farm','Applicant Four','applicant-four@example.test','12345678','Test','PENDING');
insert into public.application_payments(application_id,amount,currency,payment_method,payment_reference,status)
values
 ('a7100000-0000-4000-8000-000000000002',25,'GMD','Cash','verified-second','VERIFIED'),
 ('a7100000-0000-4000-8000-000000000003',25,'GMD','Cash','submitted-third','SUBMITTED');

select ok(not has_function_privilege('anon','public.submit_application_payment(uuid,uuid,numeric,text,text,text,text)','execute'),'anonymous users cannot submit application payments');
select ok(not has_function_privilege('anon','public.claim_application_approval(uuid,uuid,text)','execute'),'anonymous users cannot claim owner invitations');
select ok(not has_function_privilege('authenticated','public.admin_set_farm_status(uuid,uuid,public.farm_status,text)','execute'),'farm members cannot change farm lifecycle status');
select ok(not has_table_privilege('authenticated','private.farm_application_approval_claims','select'),'client roles cannot read private owner invitation claims');

set local role service_role;
select lives_ok($$select public.review_farm_application('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000001','AWAITING_PAYMENT','Payment instructions sent')$$,'valid application transition is recorded');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000001'),'AWAITING_PAYMENT','application reaches awaiting-payment state');
select ok(exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000001' and action='APPLICATION_STATUS_CHANGED' and metadata->>'from'='PENDING' and metadata->>'to'='AWAITING_PAYMENT'),'application status transition is audited with before and after states');

select lives_ok($$select public.submit_application_payment('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000001',25,'gmd','Cash','atomic-reference',null)$$,'payment insertion and status advancement run in one transaction');
select is((select count(*)::integer from public.application_payments where application_id='a7100000-0000-4000-8000-000000000001' and payment_reference='atomic-reference'),1,'payment record is inserted');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000001'),'PAYMENT_REVIEW','same transaction advances application to payment review');
select ok(exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000001' and action='APPLICATION_PAYMENT_SUBMITTED'),'payment submission is audited');
select throws_ok($$select public.submit_application_payment('a7100000-0000-4000-8000-000000000004','a7000000-0000-4000-8000-000000000001',25,'GMD','Cash','invalid-state-reference',null)$$,'23514',null,'payment submission rejects applications outside payment states');
select is((select count(*)::integer from public.application_payments where application_id='a7100000-0000-4000-8000-000000000004'),0,'rejected payment workflow leaves no partial payment record');

select lives_ok($$select public.review_application_payment('a7100000-0000-4000-8000-000000000001',(select id from public.application_payments where payment_reference='atomic-reference'),'a7000000-0000-4000-8000-000000000001','VERIFIED','Reference checked')$$,'submitted payment can be verified once');
select is((select status::text from public.application_payments where payment_reference='atomic-reference'),'VERIFIED','payment is explicitly marked verified');
select ok(exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000001' and action='APPLICATION_PAYMENT_REVIEWED' and metadata->>'decision'='VERIFIED'),'payment decision is audited');
select throws_ok($$select public.review_application_payment('a7100000-0000-4000-8000-000000000001',(select id from public.application_payments where payment_reference='atomic-reference'),'a7000000-0000-4000-8000-000000000001','REJECTED','Changed decision')$$,'P0002',null,'a verified payment cannot be silently changed or counted twice');

select lives_ok($$select public.review_application_payment('a7100000-0000-4000-8000-000000000003',(select id from public.application_payments where payment_reference='submitted-third'),'a7000000-0000-4000-8000-000000000001','REJECTED','Reference invalid')$$,'submitted payment can be rejected');
select is((select status::text from public.application_payments where payment_reference='submitted-third'),'REJECTED','rejected payment is not treated as verified');

create temporary table test_approval_claim(data jsonb);
select lives_ok($$insert into test_approval_claim select public.claim_application_approval('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000001','new-owner@example.test')$$,'verified application receives one durable owner invitation claim');
select ok((select data->>'claim_token' is not null and data->>'farm_name'='Atomic Farm' from test_approval_claim),'claim includes token and farm name needed by the API');
select throws_ok($$select public.claim_application_approval('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000001','new-owner@example.test')$$,'23505',null,'the same application cannot be claimed by concurrent API instances');
select throws_ok($$select public.claim_application_approval('a7100000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','new-owner@example.test')$$,'23505',null,'the same owner email cannot be claimed for another application');
select throws_ok($$select public.claim_application_approval('a7100000-0000-4000-8000-000000000003','a7000000-0000-4000-8000-000000000001','unpaid-owner@example.test')$$,'23514',null,'a rejected payment cannot claim an owner invitation');

select lives_ok($$select public.record_application_owner_invitation('a7100000-0000-4000-8000-000000000001',(select (data->>'claim_token')::uuid from test_approval_claim),'a7000000-0000-4000-8000-000000000002')$$,'invited Auth user must match the claimed email');
reset role;
select is((select state from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000001'),'INVITED','claim records the invitation before provisioning');
set local role service_role;
select lives_ok($$select public.provision_approved_farm('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000002','atomic-farm')$$,'recorded verified owner invitation provisions the farm');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000001'),'APPROVED','provisioning approves the application atomically');
select ok(exists(select 1 from public.farms f join public.farm_memberships m on m.farm_id=f.id where f.application_id='a7100000-0000-4000-8000-000000000001' and m.user_id='a7000000-0000-4000-8000-000000000002' and m.role='OWNER'),'provisioning creates exactly the requested owner membership');
reset role;
select is((select state from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000001'),'COMPLETED','approval claim is completed in the provisioning transaction');
set local role service_role;
select ok(exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000001' and action='FARM_PROVISIONED'),'farm provisioning is transactionally audited');
select throws_ok($$select public.provision_approved_farm('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000002','atomic-farm')$$,'23514',null,'completed approval cannot provision a second farm');

create temporary table test_farm(data jsonb);
insert into test_farm select to_jsonb(f) from public.farms f where f.application_id='a7100000-0000-4000-8000-000000000001';
select lives_ok($$select public.admin_set_farm_status((select (data->>'id')::uuid from test_farm),'a7000000-0000-4000-8000-000000000001','SUSPENDED','Regulatory review')$$,'platform administrator can suspend an active farm with a reason');
select is((select status::text from public.farms where application_id='a7100000-0000-4000-8000-000000000001'),'SUSPENDED','farm status changes to suspended');
select ok(exists(select 1 from public.audit_logs where farm_id=(select (data->>'id')::uuid from test_farm) and action='FARM_SUSPENDED' and metadata->>'reason'='Regulatory review'),'suspension reason and event are audited');
select lives_ok($$select public.admin_set_farm_status((select (data->>'id')::uuid from test_farm),'a7000000-0000-4000-8000-000000000001','ACTIVE','Review completed')$$,'platform administrator can reactivate a suspended farm with a reason');
select is((select status::text from public.farms where application_id='a7100000-0000-4000-8000-000000000001'),'ACTIVE','farm status returns to active');
select throws_ok($$select public.admin_set_farm_status((select (data->>'id')::uuid from test_farm),'a7000000-0000-4000-8000-000000000001','CLOSED','Close farm')$$,'22023',null,'closed status is not available through suspension controls');
select ok(not has_column_privilege('authenticated','public.farms','status','UPDATE'),'authenticated farm users cannot update their own farm status directly');

select lives_ok($$insert into public.farm_staff_invitations(farm_id,email,role,permissions,invited_by,auth_user_id,status,expires_at) values((select (data->>'id')::uuid from test_farm),'new-staff@example.test','WORKER','{}','a7000000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000003','SENT',now()+interval '1 day')$$,'fixture invitation is scoped to its farm');
select lives_ok($$select public.admin_set_farm_status((select (data->>'id')::uuid from test_farm),'a7000000-0000-4000-8000-000000000001','SUSPENDED','Temporary review')$$,'farm is suspended before invitation acceptance test');
set local role authenticated;
select set_config('request.jwt.claim.sub','a7000000-0000-4000-8000-000000000003',true);
select throws_ok($$select public.accept_farm_staff_invitation()$$,'P0002',null,'invitation for a suspended farm cannot be accepted');
reset role;
select is((select count(*)::integer from public.farm_memberships where user_id='a7000000-0000-4000-8000-000000000003'),0,'failed acceptance creates no active membership');

reset role;
select * from finish();
rollback;
