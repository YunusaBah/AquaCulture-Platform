-- Contract tests for migrations 202612310008 and 202701010001 through 005.
-- Run only in a disposable local Supabase database with `supabase test db`.
begin;
select plan(157);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('a7000000-0000-4000-8000-000000000001','authenticated','authenticated','audit-admin@example.test','',now(),now(),now()),
 ('a7000000-0000-4000-8000-000000000002','authenticated','authenticated','new-owner@example.test','',now(),now(),now()),
 ('a7000000-0000-4000-8000-000000000003','authenticated','authenticated','new-staff@example.test','',now(),now(),now()),
 ('a7000000-0000-4000-8000-000000000004','authenticated','authenticated','confirmed-release@example.test','',now(),now(),now()),
 ('a7000000-0000-4000-8000-000000000005','authenticated','authenticated','legacy-released-owner@example.test','',now(),now(),now()),
 ('a7000000-0000-4000-8000-000000000006','authenticated','authenticated','inflight-owner@example.test','',now(),now(),now());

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
insert into public.application_payments(application_id,amount,currency,payment_method,payment_reference,status)
values('a7100000-0000-4000-8000-000000000002',25,'GMD','Cash','rollback-review','SUBMITTED');

select is((select array_agg(e.enumlabel order by e.enumsortorder)::text from pg_type t join pg_namespace n on n.oid=t.typnamespace join pg_enum e on e.enumtypid=t.oid where n.nspname='public' and t.typname='farm_application_status'),'{PENDING,AWAITING_PAYMENT,PAYMENT_REVIEW,APPROVED,REJECTED,SUSPENDED}','application status enum matches the workflow states');
select is((select array_agg(e.enumlabel order by e.enumsortorder)::text from pg_type t join pg_namespace n on n.oid=t.typnamespace join pg_enum e on e.enumtypid=t.oid where n.nspname='public' and t.typname='application_payment_status'),'{SUBMITTED,VERIFIED,REJECTED}','payment status enum matches submitted and review decisions');

select ok(not has_function_privilege('anon','public.submit_application_payment(uuid,uuid,numeric,text,text,text,text)','execute'),'anonymous users cannot submit application payments');
select ok(not has_function_privilege('anon','public.claim_application_approval(uuid,uuid,text)','execute'),'anonymous users cannot claim owner invitations');
select ok(not has_function_privilege('authenticated','public.admin_set_farm_status(uuid,uuid,public.farm_status,text)','execute'),'farm members cannot change farm lifecycle status');
select ok(not has_table_privilege('authenticated','private.farm_application_approval_claims','select'),'client roles cannot read private owner invitation claims');
select ok(not has_function_privilege('anon','public.review_farm_application(uuid,uuid,public.farm_application_status,text)','execute'),'anonymous users cannot review application status');
select ok(not has_function_privilege('authenticated','public.review_farm_application(uuid,uuid,public.farm_application_status,text)','execute'),'authenticated farm users cannot review application status directly');
select ok(has_function_privilege('service_role','public.review_farm_application(uuid,uuid,public.farm_application_status,text)','execute'),'the trusted API service role can execute status review');
select ok(not has_function_privilege('authenticated','public.submit_application_payment(uuid,uuid,numeric,text,text,text,text)','execute'),'authenticated farm users cannot submit application payments directly');
select ok(has_function_privilege('service_role','public.submit_application_payment(uuid,uuid,numeric,text,text,text,text)','execute'),'the trusted API service role can submit payments');
select ok(not has_function_privilege('anon','public.review_application_payment(uuid,uuid,uuid,text,text)','execute'),'anonymous users cannot review payments');
select ok(not has_function_privilege('authenticated','public.review_application_payment(uuid,uuid,uuid,text,text)','execute'),'authenticated farm users cannot review payments directly');
select ok(has_function_privilege('service_role','public.review_application_payment(uuid,uuid,uuid,text,text)','execute'),'the trusted API service role can execute payment review');
select ok(not has_function_privilege('authenticated','public.claim_application_approval(uuid,uuid,text)','execute'),'authenticated farm users cannot claim owner invitations directly');
select ok(has_function_privilege('service_role','public.claim_application_approval(uuid,uuid,text)','execute'),'the trusted API service role can claim owner invitations');
select ok(not has_function_privilege('authenticated','public.record_application_owner_invitation(uuid,uuid,uuid,uuid,boolean)','execute'),'authenticated farm users cannot attach owner invitations directly');
select ok(has_function_privilege('service_role','public.record_application_owner_invitation(uuid,uuid,uuid,uuid,boolean)','execute'),'the trusted API service role can record owner invitations');
select ok(not has_function_privilege('anon','public.begin_application_owner_invitation(uuid,uuid,uuid)','execute'),'anonymous users cannot dispatch owner invitations');
select ok(has_function_privilege('service_role','public.begin_application_owner_invitation(uuid,uuid,uuid)','execute'),'the trusted API service role can dispatch owner invitations');
select ok(not has_function_privilege('authenticated','public.release_application_approval_claim(uuid,uuid,text)','execute'),'farm users cannot release owner approval claims');
select ok(has_function_privilege('service_role','public.release_application_approval_claim(uuid,uuid,text)','execute'),'the trusted API role can explicitly release owner claims');
select ok(not has_table_privilege('authenticated','private.farm_application_approval_claim_events','select'),'claim history is not readable by authenticated users');
select ok(not has_table_privilege('service_role','private.farm_application_approval_claim_events','select'),'claim history is writable only through privileged RPCs');
select ok(not has_function_privilege('authenticated','public.provision_approved_farm(uuid,uuid,uuid,uuid,text)','execute'),'authenticated farm users cannot provision farms directly');
select ok(has_function_privilege('service_role','public.provision_approved_farm(uuid,uuid,uuid,uuid,text)','execute'),'the trusted API service role can provision approved farms');
select ok(to_regprocedure('public.provision_approved_farm(uuid,uuid,text)') is null,'legacy three-argument provisioning RPC is retired');
select ok(to_regprocedure('public.provision_approved_farm(uuid,uuid,uuid,uuid,text)') is not null,'current token-bound provisioning RPC is installed');
select ok(not has_function_privilege('anon','public.admin_set_farm_status(uuid,uuid,public.farm_status,text)','execute'),'anonymous users cannot change farm lifecycle status');
select ok(has_function_privilege('service_role','public.admin_set_farm_status(uuid,uuid,public.farm_status,text)','execute'),'the trusted API service role can administer farm lifecycle status');
select ok(not has_table_privilege('anon','private.farm_application_approval_claims','select'),'anonymous users cannot read private owner invitation claims');
select ok(not has_table_privilege('service_role','private.farm_application_approval_claims','select'),'the service role uses claim RPCs rather than direct table reads');

set local role service_role;
select lives_ok($$select public.review_farm_application('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000001','AWAITING_PAYMENT','Payment instructions sent')$$,'valid application transition is recorded');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000001'),'AWAITING_PAYMENT','application reaches awaiting-payment state');
select ok(exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000001' and action='APPLICATION_STATUS_CHANGED' and metadata->>'from'='PENDING' and metadata->>'to'='AWAITING_PAYMENT'),'application status transition is audited with before and after states');
select throws_ok($$select public.review_farm_application('a7100000-0000-4000-8000-000000000004','a7000000-0000-4000-8000-000000000001','PAYMENT_REVIEW','Invalid skipped state')$$,'23514',null,'invalid application transition is rejected');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000004'),'PENDING','rejected transition leaves application status unchanged');
select ok(not exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000004' and action='APPLICATION_STATUS_CHANGED'),'rejected transition writes no partial audit record');
select throws_ok($$select public.review_farm_application('a7100000-0000-4000-8000-000000000004','a7000000-0000-4000-8000-000000000099','AWAITING_PAYMENT','Invalid actor fixture')$$,'23503',null,'invalid actor foreign key aborts an otherwise valid application update');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000004'),'PENDING','failed application update rolls back the status change');
select ok(not exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000004' and action='APPLICATION_STATUS_CHANGED'),'failed application update leaves no partial audit event');

select lives_ok($$select public.submit_application_payment('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000001',25,'gmd','Cash','atomic-reference',null)$$,'payment insertion and status advancement run in one transaction');
select is((select count(*)::integer from public.application_payments where application_id='a7100000-0000-4000-8000-000000000001' and payment_reference='atomic-reference'),1,'payment record is inserted');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000001'),'PAYMENT_REVIEW','same transaction advances application to payment review');
select ok(exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000001' and action='APPLICATION_PAYMENT_SUBMITTED'),'payment submission is audited');
select throws_ok($$select public.submit_application_payment('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000001',25,'GMD','Cash','atomic-reference',null)$$,'23505',null,'duplicate payment reference for the same application is rejected');
select is((select count(*)::integer from public.application_payments where application_id='a7100000-0000-4000-8000-000000000001' and payment_reference='atomic-reference'),1,'duplicate payment submission creates no second payment row');
select is((select count(*)::integer from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000001' and action='APPLICATION_PAYMENT_SUBMITTED'),1,'duplicate payment submission creates no second audit event');
select throws_ok($$select public.submit_application_payment('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000001',10.001,'GMD','Cash','fractional-reference',null)$$,'22023',null,'payment amounts with fractions smaller than one cent are rejected');
select is((select count(*)::integer from public.application_payments where payment_reference='fractional-reference'),0,'invalid payment amount creates no payment row');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000001'),'PAYMENT_REVIEW','invalid payment amount leaves application status unchanged');
select throws_ok($$select public.submit_application_payment('a7100000-0000-4000-8000-000000000004','a7000000-0000-4000-8000-000000000001',25,'GMD','Cash','invalid-state-reference',null)$$,'23514',null,'payment submission rejects applications outside payment states');
select is((select count(*)::integer from public.application_payments where application_id='a7100000-0000-4000-8000-000000000004'),0,'rejected payment workflow leaves no partial payment record');

select lives_ok($$select public.review_application_payment('a7100000-0000-4000-8000-000000000001',(select id from public.application_payments where payment_reference='atomic-reference'),'a7000000-0000-4000-8000-000000000001','VERIFIED','Reference checked')$$,'submitted payment can be verified once');
select is((select status::text from public.application_payments where payment_reference='atomic-reference'),'VERIFIED','payment is explicitly marked verified');
select ok(exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000001' and action='APPLICATION_PAYMENT_REVIEWED' and metadata->>'decision'='VERIFIED'),'payment decision is audited');
select throws_ok($$select public.review_application_payment('a7100000-0000-4000-8000-000000000003',(select id from public.application_payments where payment_reference='atomic-reference'),'a7000000-0000-4000-8000-000000000001','REJECTED','Cross-application attempt')$$,'P0002',null,'a payment cannot be reviewed through another application ID');
select is((select status::text from public.application_payments where payment_reference='atomic-reference'),'VERIFIED','cross-application review leaves payment status unchanged');
select ok(not exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000003' and action='APPLICATION_PAYMENT_REVIEWED' and metadata->>'payment_id'=(select id::text from public.application_payments where payment_reference='atomic-reference')),'cross-application review writes no audit event');
select throws_ok($$select public.review_application_payment('a7100000-0000-4000-8000-000000000001',(select id from public.application_payments where payment_reference='atomic-reference'),'a7000000-0000-4000-8000-000000000001','REJECTED','Changed decision')$$,'P0002',null,'a verified payment cannot be silently changed or counted twice');
select throws_ok($$select public.review_application_payment('a7100000-0000-4000-8000-000000000003',(select id from public.application_payments where payment_reference='submitted-third'),'a7000000-0000-4000-8000-000000000099','REJECTED','Invalid actor fixture')$$,'23503',null,'invalid actor foreign key aborts a payment review');
select is((select status::text from public.application_payments where payment_reference='submitted-third'),'SUBMITTED','failed payment review rolls back the enum status change');
select ok(not exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000003' and action='APPLICATION_PAYMENT_REVIEWED'),'failed payment review leaves no partial audit event');
select throws_ok($$select public.review_application_payment('a7100000-0000-4000-8000-000000000003',(select id from public.application_payments where payment_reference='submitted-third'),'a7000000-0000-4000-8000-000000000001','INVALID','Invalid decision')$$,'22023',null,'an unsupported payment decision is rejected before enum assignment');
select is((select status::text from public.application_payments where payment_reference='submitted-third'),'SUBMITTED','invalid decision leaves payment status unchanged');
select ok(not exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000003' and action='APPLICATION_PAYMENT_REVIEWED'),'invalid decision writes no partial audit event');

select lives_ok($$select public.review_application_payment('a7100000-0000-4000-8000-000000000003',(select id from public.application_payments where payment_reference='submitted-third'),'a7000000-0000-4000-8000-000000000001','REJECTED','Reference invalid')$$,'submitted payment can be rejected');
select is((select status::text from public.application_payments where payment_reference='submitted-third'),'REJECTED','rejected payment is not treated as verified');
select ok(exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000003' and action='APPLICATION_PAYMENT_REVIEWED' and metadata->>'decision'='REJECTED'),'payment rejection is audited');

reset role;
create function private.test_fail_workflow_audit_insert() returns trigger
language plpgsql security definer set search_path=''
as $$ begin
 if new.action in ('APPLICATION_STATUS_CHANGED','APPLICATION_PAYMENT_REVIEWED') then
  raise exception 'test-only audit failure' using errcode='23514';
 end if;
 return new;
end $$;
create trigger test_fail_workflow_audit before insert on public.audit_logs
for each row execute function private.test_fail_workflow_audit_insert();
set local role service_role;
select throws_ok($$select public.review_farm_application('a7100000-0000-4000-8000-000000000004','a7000000-0000-4000-8000-000000000001','AWAITING_PAYMENT','Audit rollback test')$$,'23514',null,'audit insertion failure aborts an application status transition');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000004'),'PENDING','audit failure rolls back the application status update');
select ok(not exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000004' and action='APPLICATION_STATUS_CHANGED'),'audit failure leaves no partial application event');
select throws_ok($$select public.review_application_payment('a7100000-0000-4000-8000-000000000002',(select id from public.application_payments where payment_reference='rollback-review'),'a7000000-0000-4000-8000-000000000001','VERIFIED','Audit rollback test')$$,'23514',null,'audit insertion failure aborts a payment decision');
select is((select status::text from public.application_payments where payment_reference='rollback-review'),'SUBMITTED','audit failure rolls back the payment enum update');
select ok(not exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000002' and action='APPLICATION_PAYMENT_REVIEWED' and metadata->>'payment_id'=(select id::text from public.application_payments where payment_reference='rollback-review')),'audit failure leaves no partial payment event');
reset role;
drop trigger test_fail_workflow_audit on public.audit_logs;
drop function private.test_fail_workflow_audit_insert();
-- Later assertions inspect internal state after the earlier ACL contract has
-- been verified. This temporary grant is rolled back with the whole test.
grant select on private.farm_application_approval_claims to service_role;
grant select on private.farm_application_approval_claim_events to service_role;
set local role service_role;

create temporary table test_approval_claim(data jsonb);
select lives_ok($$insert into test_approval_claim select public.claim_application_approval('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000001','new-owner@example.test')$$,'verified application receives one durable owner invitation claim');
select ok((select data->>'claim_token' is not null and data->>'farm_name'='Atomic Farm' from test_approval_claim),'claim includes token and farm name needed by the API');
select is((select public.claim_application_approval('a7100000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000001','new-owner@example.test')->>'claim_token'),(select data->>'claim_token' from test_approval_claim),'retrying the same application and email resumes the same claim token');
select throws_ok($$select public.claim_application_approval('a7100000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','new-owner@example.test')$$,'23505',null,'the same owner email cannot be claimed for another application');
select throws_ok($$select public.claim_application_approval('a7100000-0000-4000-8000-000000000003','a7000000-0000-4000-8000-000000000001','unpaid-owner@example.test')$$,'23514',null,'a rejected payment cannot claim an owner invitation');
select is((select data->>'state' from test_approval_claim),'CLAIMED','new durable claim begins in CLAIMED state');
create temporary table test_invitation_dispatch(data jsonb);
select lives_ok($$insert into test_invitation_dispatch select public.begin_application_owner_invitation('a7100000-0000-4000-8000-000000000001',(select (data->>'claim_token')::uuid from test_approval_claim),'a7000000-0000-4000-8000-000000000001')$$,'first claim transition reserves invitation dispatch');
select ok((select (data->>'dispatch_allowed')::boolean from test_invitation_dispatch),'first dispatcher is authorized to send the Auth invitation');
select is((select (public.begin_application_owner_invitation('a7100000-0000-4000-8000-000000000001',(select (data->>'claim_token')::uuid from test_approval_claim),'a7000000-0000-4000-8000-000000000001')->>'dispatch_allowed')::boolean),false,'retrying INVITING claim cannot dispatch a duplicate invitation');
select ok(not has_table_privilege('service_role','private.farm_application_approval_claims','select'),'the trusted API role cannot bypass the invitation claim RPC');

select lives_ok($$select public.record_application_owner_invitation('a7100000-0000-4000-8000-000000000001',(select (data->>'claim_token')::uuid from test_approval_claim),'a7000000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001',true)$$,'invited Auth user and completed Auth call are recorded against the claim');
select lives_ok($$select public.record_application_owner_invitation('a7100000-0000-4000-8000-000000000001',(select (data->>'claim_token')::uuid from test_approval_claim),'a7000000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001',true)$$,'recording the same Auth invitation is idempotent');
reset role;
select ok(has_function_privilege('service_role','public.provision_approved_farm(uuid,uuid,uuid,uuid,text)','execute'),'provisioning remains available only through the privileged token-bound RPC');
create function private.test_fail_farm_provision_audit() returns trigger
language plpgsql security definer set search_path=''
as $$ begin
 if new.action='FARM_PROVISIONED' then raise exception 'test-only provision audit failure' using errcode='23514'; end if;
 return new;
end $$;
create trigger test_fail_farm_provision_audit before insert on public.audit_logs
for each row execute function private.test_fail_farm_provision_audit();
set local role service_role;
select throws_ok($$select public.provision_approved_farm('a7100000-0000-4000-8000-000000000001',(select (data->>'claim_token')::uuid from test_approval_claim),'a7000000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','atomic-farm')$$,'23514',null,'provision audit failure aborts farm creation');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000001'),'PAYMENT_REVIEW','failed provisioning rolls back application approval');
select is((select count(*)::integer from public.farms where application_id='a7100000-0000-4000-8000-000000000001'),0,'failed provisioning leaves no farm');
select is((select count(*)::integer from public.farm_memberships where user_id='a7000000-0000-4000-8000-000000000002'),0,'failed provisioning leaves no owner membership');
select is((select state from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000001'),'INVITED','failed provisioning leaves the invitation claim retryable');
reset role;
drop trigger test_fail_farm_provision_audit on public.audit_logs;
drop function private.test_fail_farm_provision_audit();
set local role service_role;
select lives_ok($$select public.provision_approved_farm('a7100000-0000-4000-8000-000000000001',(select (data->>'claim_token')::uuid from test_approval_claim),'a7000000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','atomic-farm')$$,'recorded verified owner invitation provisions the farm');
select is((select status::text from public.farm_applications where id='a7100000-0000-4000-8000-000000000001'),'APPROVED','provisioning approves the application atomically');
select ok(exists(select 1 from public.farms f join public.farm_memberships m on m.farm_id=f.id where f.application_id='a7100000-0000-4000-8000-000000000001' and m.user_id='a7000000-0000-4000-8000-000000000002' and m.role='OWNER'),'provisioning creates exactly the requested owner membership');
reset role;
select is((select state from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000001'),'COMPLETED','approval claim is completed in the provisioning transaction');
set local role service_role;
select ok(exists(select 1 from public.audit_logs where entity_id='a7100000-0000-4000-8000-000000000001' and action='FARM_PROVISIONED'),'farm provisioning is transactionally audited');
select throws_ok($$select public.claim_application_approval('a7100000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','new-owner@example.test')$$,'23505',null,'an Auth user with existing farm membership cannot be claimed for another farm');
select lives_ok($$select public.provision_approved_farm('a7100000-0000-4000-8000-000000000001',(select (data->>'claim_token')::uuid from test_approval_claim),'a7000000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','atomic-farm')$$,'retrying completed provisioning is idempotent');
select is((select public.provision_approved_farm('a7100000-0000-4000-8000-000000000001',(select (data->>'claim_token')::uuid from test_approval_claim),'a7000000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','atomic-farm')),(select id from public.farms where application_id='a7100000-0000-4000-8000-000000000001'),'completed replay returns the existing farm idempotently');
select is((select count(*)::integer from public.farms where application_id='a7100000-0000-4000-8000-000000000001'),1,'completed replay does not create a duplicate farm');

create temporary table test_recovery_claim(data jsonb);
select lives_ok($$insert into test_recovery_claim select public.claim_application_approval('a7100000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','recoverable-owner@example.test')$$,'verified second application can reserve a recoverable owner claim');
select lives_ok($$select public.release_application_approval_claim('a7100000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','No invitation dispatch was started.')$$,'a claim with no dispatch in progress can be released with a reason');
select is((select state from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000002'),'RELEASED','released claim leaves its state visible');
select throws_ok($$select public.begin_application_owner_invitation('a7100000-0000-4000-8000-000000000002',(select (data->>'claim_token')::uuid from test_recovery_claim),'a7000000-0000-4000-8000-000000000001')$$,'23514',null,'released claim token cannot dispatch an invitation');
select lives_ok($$select public.claim_application_approval('a7100000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','replacement-owner@example.test')$$,'explicit release permits a fresh claim with a replacement email');
select is((select claim_generation from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000002'),2,'replacement claim increments generation instead of erasing history');
select throws_ok($$select public.record_application_owner_invitation('a7100000-0000-4000-8000-000000000002',(select (data->>'claim_token')::uuid from test_recovery_claim),'a7000000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001',true)$$,'P0002',null,'old claim token cannot record an invitation after reopening');
select throws_ok($$select public.provision_approved_farm('a7100000-0000-4000-8000-000000000002',(select (data->>'claim_token')::uuid from test_recovery_claim),'a7000000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000001','stale-farm')$$,'23514',null,'old claim token cannot provision after reopening');
select is((select count(*)::integer from private.farm_application_approval_claim_events where application_id='a7100000-0000-4000-8000-000000000002' and event_type='OWNER_APPROVAL_CLAIM_RELEASED'),1,'release reason and transition remain in immutable claim history');

insert into public.farm_applications(id,farm_name,applicant_name,email,phone,location,status)
values('a7100000-0000-4000-8000-000000000005','In Flight Farm','Applicant Five','applicant-five@example.test','12345678','Test','PAYMENT_REVIEW');
insert into public.application_payments(application_id,amount,currency,payment_method,payment_reference,status)
values('a7100000-0000-4000-8000-000000000005',25,'GMD','Cash','verified-in-flight','VERIFIED');
create temporary table test_inflight_claim(data jsonb);
select lives_ok($$insert into test_inflight_claim select public.claim_application_approval('a7100000-0000-4000-8000-000000000005','a7000000-0000-4000-8000-000000000001','inflight-owner@example.test')$$,'verified application receives a claim for invitation race test');
select lives_ok($$select public.begin_application_owner_invitation('a7100000-0000-4000-8000-000000000005',(select (data->>'claim_token')::uuid from test_inflight_claim),'a7000000-0000-4000-8000-000000000001')$$,'invitation dispatch transitions claim to INVITING');
select throws_ok($$select public.release_application_approval_claim('a7100000-0000-4000-8000-000000000005','a7000000-0000-4000-8000-000000000001','Operator wants to retry invite.')$$,'23514',null,'INVITING claim cannot be released while Auth may still finish');
select is((select state from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000005'),'INVITING','rejected release preserves the in-flight claim generation');
select lives_ok($$select public.record_application_owner_invitation('a7100000-0000-4000-8000-000000000005',(select (data->>'claim_token')::uuid from test_inflight_claim),'a7000000-0000-4000-8000-000000000006','a7000000-0000-4000-8000-000000000001',false)$$,'recovered Auth identity can be recorded while dispatch outcome stays uncertain');
select throws_ok($$select public.release_application_approval_claim('a7100000-0000-4000-8000-000000000005','a7000000-0000-4000-8000-000000000001','Operator wants to retry invite.')$$,'23514',null,'INVITED claim with uncertain dispatch outcome cannot be released');
select is((select invitation_outcome_confirmed from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000005'),false,'recovered identity retains an explicit unconfirmed Auth outcome');

insert into public.farm_applications(id,farm_name,applicant_name,email,phone,location,status)
values('a7100000-0000-4000-8000-000000000006','Confirmed Release Farm','Applicant Six','applicant-six@example.test','12345678','Test','PAYMENT_REVIEW');
insert into public.application_payments(application_id,amount,currency,payment_method,payment_reference,status)
values('a7100000-0000-4000-8000-000000000006',25,'GMD','Cash','verified-release','VERIFIED');
create temporary table test_confirmed_release_claim(data jsonb);
select lives_ok($$insert into test_confirmed_release_claim select public.claim_application_approval('a7100000-0000-4000-8000-000000000006','a7000000-0000-4000-8000-000000000001','confirmed-release@example.test')$$,'another verified application receives a claim for confirmed release');
select lives_ok($$select public.begin_application_owner_invitation('a7100000-0000-4000-8000-000000000006',(select (data->>'claim_token')::uuid from test_confirmed_release_claim),'a7000000-0000-4000-8000-000000000001')$$,'confirmed release case reserves Auth dispatch');
select lives_ok($$select public.record_application_owner_invitation('a7100000-0000-4000-8000-000000000006',(select (data->>'claim_token')::uuid from test_confirmed_release_claim),'a7000000-0000-4000-8000-000000000004','a7000000-0000-4000-8000-000000000001',true)$$,'terminal Auth response is explicitly recorded');
select throws_ok($$select public.release_application_approval_claim('a7100000-0000-4000-8000-000000000006','a7000000-0000-4000-8000-000000000001','Confirmed invite must move to another email.')$$,'23514',null,'confirmed INVITED claim cannot be released from its Auth user association');
select is((select state from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000006'),'INVITED','rejected release preserves the confirmed invitation state');
select is((select data->>'claim_token' from public.claim_application_approval('a7100000-0000-4000-8000-000000000006','a7000000-0000-4000-8000-000000000001','confirmed-release@example.test')),(select data->>'claim_token' from test_confirmed_release_claim),'same-email retry retains the original claim token after confirmed invitation');
select is((select claim_generation from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000006'),1,'same-email retry does not create a new claim generation');
select is((select invited_user_id from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000006'),'a7000000-0000-4000-8000-000000000004'::uuid,'same-email retry retains the existing Auth user association');
select is((select public.provision_approved_farm('a7100000-0000-4000-8000-000000000006',(select (data->>'claim_token')::uuid from test_confirmed_release_claim),'a7000000-0000-4000-8000-000000000004','a7000000-0000-4000-8000-000000000001','confirmed-release-farm')) is not null,true,'same-email retry can provision with the original confirmed claim token');

insert into public.farm_applications(id,farm_name,applicant_name,email,phone,location,status)
values
 ('a7100000-0000-4000-8000-000000000007','Changed Status Farm','Applicant Seven','applicant-seven@example.test','12345678','Test','PAYMENT_REVIEW'),
 ('a7100000-0000-4000-8000-000000000008','Changed Payment Farm','Applicant Eight','applicant-eight@example.test','12345678','Test','PAYMENT_REVIEW');
insert into public.application_payments(application_id,amount,currency,payment_method,payment_reference,status)
values
 ('a7100000-0000-4000-8000-000000000007',25,'GMD','Cash','verified-status-change','VERIFIED'),
 ('a7100000-0000-4000-8000-000000000008',25,'GMD','Cash','verified-payment-change','VERIFIED');
create temporary table test_status_changed_claim(data jsonb);
create temporary table test_payment_changed_claim(data jsonb);
select lives_ok($$insert into test_status_changed_claim select public.claim_application_approval('a7100000-0000-4000-8000-000000000007','a7000000-0000-4000-8000-000000000001','status-change-owner@example.test')$$,'eligible application receives a claim before status changes');
select lives_ok($$insert into test_payment_changed_claim select public.claim_application_approval('a7100000-0000-4000-8000-000000000008','a7000000-0000-4000-8000-000000000001','payment-change-owner@example.test')$$,'eligible application receives a claim before payment changes');
update public.farm_applications set status='REJECTED' where id='a7100000-0000-4000-8000-000000000007';
update public.application_payments set status='REJECTED' where application_id='a7100000-0000-4000-8000-000000000008' and payment_reference='verified-payment-change';
select throws_ok($$select public.begin_application_owner_invitation('a7100000-0000-4000-8000-000000000007',(select (data->>'claim_token')::uuid from test_status_changed_claim),'a7000000-0000-4000-8000-000000000001')$$,'23514',null,'invitation dispatch rejects an application whose status became ineligible');
select is((select state from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000007'),'CLAIMED','status revalidation leaves the claim undispatched');
select throws_ok($$select public.begin_application_owner_invitation('a7100000-0000-4000-8000-000000000008',(select (data->>'claim_token')::uuid from test_payment_changed_claim),'a7000000-0000-4000-8000-000000000001')$$,'23514',null,'invitation dispatch rejects an application without a remaining verified payment');
select is((select state from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000008'),'CLAIMED','payment revalidation leaves the claim undispatched');

insert into public.farm_applications(id,farm_name,applicant_name,email,phone,location,status)
values('a7100000-0000-4000-8000-000000000009','Legacy Released Farm','Applicant Nine','applicant-nine@example.test','12345678','Test','PAYMENT_REVIEW');
insert into public.application_payments(application_id,amount,currency,payment_method,payment_reference,status)
values('a7100000-0000-4000-8000-000000000009',25,'GMD','Cash','verified-legacy-release','VERIFIED');
create temporary table test_legacy_released_claim(data jsonb);
select lives_ok($$insert into test_legacy_released_claim select public.claim_application_approval('a7100000-0000-4000-8000-000000000009','a7000000-0000-4000-8000-000000000001','legacy-released-owner@example.test')$$,'legacy release fixture begins with an eligible claim');
select lives_ok($$select public.begin_application_owner_invitation('a7100000-0000-4000-8000-000000000009',(select (data->>'claim_token')::uuid from test_legacy_released_claim),'a7000000-0000-4000-8000-000000000001')$$,'legacy release fixture reserves its invitation');
select lives_ok($$select public.record_application_owner_invitation('a7100000-0000-4000-8000-000000000009',(select (data->>'claim_token')::uuid from test_legacy_released_claim),'a7000000-0000-4000-8000-000000000005','a7000000-0000-4000-8000-000000000001',true)$$,'legacy release fixture records its Auth user');
update private.farm_application_approval_claims set state='RELEASED',released_at=now(),released_by='a7000000-0000-4000-8000-000000000001',release_reason='Legacy unsafe confirmed release.' where application_id='a7100000-0000-4000-8000-000000000009';
insert into private.farm_application_approval_claim_events(application_id,claim_token,claim_generation,owner_email,from_state,to_state,event_type,actor_user_id,invited_user_id,reason)
select application_id,claim_token,claim_generation,owner_email,'INVITED','RELEASED','OWNER_APPROVAL_CLAIM_RELEASED','a7000000-0000-4000-8000-000000000001',invited_user_id,'Legacy unsafe confirmed release.' from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000009';
select throws_ok($$select public.claim_application_approval('a7100000-0000-4000-8000-000000000009','a7000000-0000-4000-8000-000000000001','legacy-released-owner@example.test')$$,'23514',null,'same-email retry cannot reopen a legacy released claim associated with an Auth user');
select is((select claim_generation from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000009'),1,'blocked legacy release does not rotate the claim generation or token');
select is((select invited_user_id from private.farm_application_approval_claims where application_id='a7100000-0000-4000-8000-000000000009'),'a7000000-0000-4000-8000-000000000005'::uuid,'blocked legacy release preserves the prior Auth user association');

create temporary table test_farm(data jsonb);
insert into test_farm select to_jsonb(f) from public.farms f where f.application_id='a7100000-0000-4000-8000-000000000001';
select lives_ok($$select public.admin_set_farm_status((select (data->>'id')::uuid from test_farm),'a7000000-0000-4000-8000-000000000001','SUSPENDED','Regulatory review')$$,'platform administrator can suspend an active farm with a reason');
select is((select status::text from public.farms where application_id='a7100000-0000-4000-8000-000000000001'),'SUSPENDED','farm status changes to suspended');
select ok(exists(select 1 from public.audit_logs where farm_id=(select (data->>'id')::uuid from test_farm) and action='FARM_SUSPENDED' and metadata->>'reason'='Regulatory review'),'suspension reason and event are audited');
select lives_ok($$select public.admin_set_farm_status((select (data->>'id')::uuid from test_farm),'a7000000-0000-4000-8000-000000000001','ACTIVE','Review completed')$$,'platform administrator can reactivate a suspended farm with a reason');
select is((select status::text from public.farms where application_id='a7100000-0000-4000-8000-000000000001'),'ACTIVE','farm status returns to active');
select throws_ok($$select public.admin_set_farm_status((select (data->>'id')::uuid from test_farm),'a7000000-0000-4000-8000-000000000001','CLOSED','Close farm')$$,'22023',null,'closed status is not available through suspension controls');
select ok(not has_column_privilege('authenticated','public.farms','status','UPDATE'),'authenticated farm users cannot update their own farm status directly');

insert into public.farm_staff_invitations(farm_id,email,role,permissions,invited_by,status,expires_at)
values
 ((select (data->>'id')::uuid from test_farm),'pending-revoke@example.test','WORKER','{}','a7000000-0000-4000-8000-000000000002','PENDING',now()+interval '1 day'),
 ((select (data->>'id')::uuid from test_farm),'sent-revoke@example.test','WORKER','{}','a7000000-0000-4000-8000-000000000002','SENT',now()+interval '1 day');
set local role authenticated;
select set_config('request.jwt.claim.sub','a7000000-0000-4000-8000-000000000002',true);
select throws_ok($$select public.cancel_farm_staff_invitation((select id from public.farm_staff_invitations where email='pending-revoke@example.test'))$$,'23514',null,'owner cannot revoke a PENDING invitation while Auth dispatch may still be in flight');
select is((select status::text from public.farm_staff_invitations where email='pending-revoke@example.test'),'PENDING','refused pending revocation preserves the invitation state');
select lives_ok($$select public.cancel_farm_staff_invitation((select id from public.farm_staff_invitations where email='sent-revoke@example.test'))$$,'owner can revoke a recorded SENT invitation');
select is((select status::text from public.farm_staff_invitations where email='sent-revoke@example.test'),'REVOKED','sent invitation revocation is recorded');
select ok(exists(select 1 from public.audit_logs where action='STAFF_INVITATION_REVOKED' and entity_id=(select id::text from public.farm_staff_invitations where email='sent-revoke@example.test')),'sent invitation revocation is audited');
reset role;
insert into public.farm_memberships(farm_id,user_id,role,is_active,permissions,created_by)
values((select (data->>'id')::uuid from test_farm),'a7000000-0000-4000-8000-000000000006','WORKER',true,'{}','a7000000-0000-4000-8000-000000000002');
insert into public.farm_staff_invitations(farm_id,email,role,permissions,invited_by,auth_user_id,status,accepted_at,expires_at)
values((select (data->>'id')::uuid from test_farm),'inflight-owner@example.test','WORKER','{}','a7000000-0000-4000-8000-000000000002','a7000000-0000-4000-8000-000000000006','ACCEPTED',now(),now()+interval '1 day');
set local role authenticated;
select set_config('request.jwt.claim.sub','a7000000-0000-4000-8000-000000000002',true);
select throws_ok($$select public.cancel_farm_staff_invitation((select id from public.farm_staff_invitations where email='inflight-owner@example.test' and status='ACCEPTED'))$$,'23514',null,'accepted staff invitation cannot be revoked through the invitation RPC');
select is((select status::text from public.farm_staff_invitations where email='inflight-owner@example.test' and status='ACCEPTED'),'ACCEPTED','refused accepted-invitation revocation preserves its terminal state');
select is((select count(*)::integer from public.farm_memberships where user_id='a7000000-0000-4000-8000-000000000006'),1,'invitation revocation does not remove the accepted staff membership');
reset role;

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
