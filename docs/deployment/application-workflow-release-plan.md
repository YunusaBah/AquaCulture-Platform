# Application workflow database release plan

## Evidence boundary

The hosted facts below were supplied from a read-only investigation; this work did not connect to or query hosted Supabase. The reported migration ledger ends at `202612310006_deny_client_access_application_intake`. The reported hosted catalog contains `public.provision_approved_farm(uuid,uuid,text)` with input names `target_application_id`, `target_owner_user_id`, and `target_slug`.

Local migration 001 uses `CREATE OR REPLACE FUNCTION` with that same three-argument identity and `uuid` result. The signature is replaceable in place if the hosted catalog matches; migration 007 now checks the argument names and result before replay. The final five-argument contract is installed by migration 004. A schema-cache reload alone cannot create missing RPCs or change database definitions.

Migration `202612310007_verify_legacy_provision_rpc.sql` is a forward-only preflight check. It requires the reported legacy three-argument function, exact input argument names, and `uuid` result; it changes no objects or records. Migration 001 uses `CREATE OR REPLACE` with that same identity and result type, so the legacy function remains callable while its implementation is updated transactionally. Migration 004 drops the transitional three-argument overload and creates the final five-argument token- and actor-bound function in the same transaction. If that drop has dependencies or later DDL fails, the transaction rolls back and the transitional function remains. No migration commits a gap with neither function.

Migration `202612310008_guard_staff_invitation_revoke.sql` is a forward-only correction for the existing staff cancellation RPC. It refuses to revoke `PENDING` invitations because the external Auth invite may still complete, and permits an owner to revoke only a recorded `SENT` invite. It does not delete Auth users or memberships; it records the revocation in the existing audit log.

The invitation-recording evolution is signature-consistent: migration 003 creates `record_application_owner_invitation(uuid,uuid,uuid,uuid) RETURNS jsonb`; migration 004 drops exactly that four-UUID identity and defines the five-argument overload `(uuid,uuid,uuid,uuid,boolean) RETURNS jsonb`. Migration 005 does not replace that function. It uses the claim states introduced by 003 (`CLAIMED`, `INVITING`, `INVITED`, `COMPLETED`, `RELEASED`) and the `invitation_outcome_confirmed` column introduced by 004. The local definitions and API calls align; PostgreSQL execution has not been performed.

The RPC implementation changes during the sequence, and the final provisioning signature changes in migration 004. Pause application-review/payment administration, invitations and provisioning from migration 001 through the completed migration sequence and matching API rollout. Do not leave an older API instance handling approval requests during that window.

## RPC contract map

The API call sites and local definitions currently agree on these contracts:

| API RPC | Local definition after full sequence | Purpose |
|---|---|---|
| `review_farm_application(target_application_id uuid, target_actor_user_id uuid, p_status farm_application_status, p_admin_notes text)` | 001 | Atomic, audited application status transition; service-role execution. |
| `submit_application_payment(target_application_id uuid, target_actor_user_id uuid, p_amount numeric, p_currency text, p_payment_method text, p_payment_reference text, p_evidence_url text)` | 001, corrected by 002 | Adds the submitted payment and advances eligible application state; service-role execution. |
| `review_application_payment(target_application_id uuid, target_payment_id uuid, target_actor_user_id uuid, p_decision text, p_admin_notes text)` | 001, corrected by 002 | Verifies or rejects a submitted payment and writes the audit event atomically; service-role execution. |
| `claim_application_approval(target_application_id uuid, target_actor_user_id uuid, p_owner_email text)` | 001, replaced by 003 and 005 | Acquires/resumes an owner claim. |
| `begin_application_owner_invitation(target_application_id uuid, target_claim_token uuid, target_actor_user_id uuid)` | 003, replaced by 004 and 005 | Revalidates application/payment eligibility and reserves one dispatch. |
| `record_application_owner_invitation(target_application_id uuid, target_claim_token uuid, target_owner_user_id uuid, target_actor_user_id uuid, p_invitation_call_completed boolean)` | 004 | Records a correlated Auth user and whether the invitation call was confirmed. |
| `provision_approved_farm(target_application_id uuid, target_claim_token uuid, target_owner_user_id uuid, target_actor_user_id uuid, target_slug text)` | 004 | Transactionally provisions one farm and owner membership from the current claim. |
| `release_application_approval_claim(target_application_id uuid, target_actor_user_id uuid, p_reason text)` | 003, hardened by 004 and 005 | Releases only a never-dispatched `CLAIMED` claim. |

Sensitive application and owner-approval RPCs are intended for `service_role`, not `PUBLIC`, `anon`, or `authenticated`. Staff invitation RPCs remain authenticated and validate active ownership inside the database. These are local definitions and expected grants; they have not been checked against the hosted catalog in this work.

## Data compatibility review

The local payment table is created by `202612180002_payment_and_provisioning.sql`, before the reported hosted head. Its status enum is `SUBMITTED`, `VERIFIED`, `REJECTED`; amounts use `numeric(12,2)` and GMD is the default. `unique(application_id,payment_reference)` rejects reuse of the same reference for one application. Both payment RPCs lock the application row. Concurrent submissions with the same application/reference serialize and one fails the unique constraint; the API maps that to HTTP 409. Distinct references are accepted as separate records. No request idempotency key exists, so network retries with a changed reference can create another record. Whether multiple payments represent installments or duplicate receipt records is not specified; do not add a broader uniqueness rule without a product decision. Migration 001/002 replace payment RPC bodies, not the payment table or existing payment rows. Migration 002 tightens future writes to exact cents and validates the enum cast. Existing amounts already stored in `numeric(12,2)` are not rewritten by that function replacement.

The foundation schema defines `farm_applications.reviewed_by/reviewed_at`; application status review and final provisioning write those fields. `submit_application_payment` also writes them while moving the application to `PAYMENT_REVIEW`. The current API exposes payment submission only under `requireAuth` plus trusted `app_metadata.platform_role = PLATFORM_ADMIN`; it passes that authenticated admin ID, not the applicant ID. The payment record has separate `verified_by/verified_at` fields for actual payment decisions. The repository does not define whether `reviewed_by/reviewed_at` mean the last administrator changing application status or only a substantive application review. No actor misattribution is established, so the draft behavior is retained pending clarification rather than changing historical/schema semantics.

Migrations 001–005 create approval claims/history and replace functions. They do not backfill or rewrite existing application, payment, farm, membership, or Auth rows. Existing approved applications and farms remain intact. They will not automatically become `COMPLETED` claims because no trusted claim token/Auth-marker history exists for legacy approvals; do not retry old approvals through the new claim workflow without a separate reviewed reconciliation plan.

The migration ledger alone is not proof of schema identity. Before applying migration 007, compare existing objects, enum labels, columns, constraints, indexes, RLS, grants, and function dependencies with the repository chain. Confirm the legacy provisioning function's input names, types, and result, and inspect dependencies. If any expected-new claim table/function exists already, or any payment/application shape differs, stop and reconcile before applying the sequence. Migration 007 checks the reported signature. Migration 001 replaces the same three-argument UUID-returning function in place; migration 004 transactionally changes to the final five-argument contract.

## Read-only preflight queries

Run these using an approved operator session against the intended project only after authorization. They are catalog/count reads; do not paste applicant names, emails, payment references, evidence URLs, credentials, or tokens into shared logs.

```sql
select version, name
from supabase_migrations.schema_migrations
order by version;

select p.oid::regprocedure as signature,
       pg_get_function_arguments(p.oid) as arguments,
       pg_get_function_result(p.oid) as result,
       p.prosecdef as security_definer,
       p.proconfig as function_settings,
       pg_get_userbyid(p.proowner) as owner,
       p.proacl as acl
from pg_catalog.pg_proc p
join pg_catalog.pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'review_farm_application', 'submit_application_payment',
    'review_application_payment', 'claim_application_approval',
    'begin_application_owner_invitation', 'record_application_owner_invitation',
    'release_application_approval_claim', 'provision_approved_farm'
  )
order by p.proname, p.oid::regprocedure::text;

select to_regclass('private.farm_application_approval_claims') as claims_table,
       to_regclass('private.farm_application_approval_claim_events') as claim_events_table,
       to_regclass('public.application_payments') as payments_table,
       to_regtype('public.farm_application_status') as application_status_type,
       to_regtype('public.application_payment_status') as payment_status_type;

select table_schema, table_name, column_name, data_type, udt_schema, udt_name,
       is_nullable, column_default
from information_schema.columns
where (table_schema = 'public' and table_name in
       ('farm_applications', 'application_payments', 'farms', 'farm_memberships'))
   or (table_schema = 'private' and table_name in
       ('farm_application_approval_claims', 'farm_application_approval_claim_events'))
order by table_schema, table_name, ordinal_position;

select schemaname, tablename, indexname, indexdef
from pg_catalog.pg_indexes
where (schemaname = 'public' and tablename in
       ('farm_applications', 'application_payments', 'farms', 'farm_memberships'))
   or (schemaname = 'private' and tablename in
       ('farm_application_approval_claims', 'farm_application_approval_claim_events'))
order by schemaname, tablename, indexname;

select n.nspname as schema_name, t.typname as enum_name,
       e.enumsortorder, e.enumlabel
from pg_catalog.pg_type t
join pg_catalog.pg_namespace n on n.oid = t.typnamespace
join pg_catalog.pg_enum e on e.enumtypid = t.oid
where n.nspname = 'public'
  and t.typname in ('farm_application_status', 'application_payment_status', 'farm_member_role', 'farm_status')
order by t.typname, e.enumsortorder;

select c.conrelid::regclass as table_name, c.conname, c.contype,
       pg_catalog.pg_get_constraintdef(c.oid) as definition
from pg_catalog.pg_constraint c
where c.conrelid in (
  'public.farm_applications'::regclass,
  'public.application_payments'::regclass,
  'public.farms'::regclass,
  'public.farm_memberships'::regclass
)
order by c.conrelid::regclass::text, c.conname;

select c.oid::regclass as table_name, c.relrowsecurity as rls_enabled,
       c.relforcerowsecurity as rls_forced, p.polname, p.polcmd,
       pg_catalog.pg_get_expr(p.polqual, p.polrelid) as using_expression,
       pg_catalog.pg_get_expr(p.polwithcheck, p.polrelid) as check_expression
from pg_catalog.pg_class c
join pg_catalog.pg_namespace n on n.oid = c.relnamespace
left join pg_catalog.pg_policy p on p.polrelid = c.oid
where (n.nspname = 'public' and c.relname in
       ('farm_applications', 'application_payments', 'farms', 'farm_memberships'))
   or (n.nspname = 'private' and c.relname in
       ('farm_application_approval_claims', 'farm_application_approval_claim_events'))
order by c.oid::regclass::text, p.polname;

select event_object_schema, event_object_table, trigger_name, event_manipulation,
       action_timing, action_statement
from information_schema.triggers
where (event_object_schema = 'public' and event_object_table in
       ('farm_applications', 'application_payments', 'farms', 'farm_memberships'))
   or (event_object_schema = 'private' and event_object_table in
       ('farm_application_approval_claims', 'farm_application_approval_claim_events'))
order by event_object_schema, event_object_table, trigger_name;

select status::text, count(*) as application_count
from public.farm_applications
group by status::text
order by status::text;

select status::text, count(*) as payment_count,
       coalesce(sum(amount), 0)::numeric(14,2) as total_amount
from public.application_payments
group by status::text
order by status::text;

select count(*) as farm_count,
       count(application_id) as farms_linked_to_applications
from public.farms;

select 'farm_applications' as table_name, count(*) as row_count,
       md5(coalesce(string_agg(md5(to_jsonb(a)::text), '' order by a.id), '')) as content_fingerprint
from public.farm_applications a
union all
select 'application_payments', count(*),
       md5(coalesce(string_agg(md5(to_jsonb(p)::text), '' order by p.id), ''))
from public.application_payments p
union all
select 'farms', count(*),
       md5(coalesce(string_agg(md5(to_jsonb(f)::text), '' order by f.id), ''))
from public.farms f
union all
select 'farm_memberships', count(*),
       md5(coalesce(string_agg(md5(to_jsonb(m)::text), '' order by m.id), ''))
from public.farm_memberships m;

select p.oid::regprocedure as legacy_function,
       d.deptype, d.classid::regclass as dependent_catalog,
       d.objid, d.refclassid::regclass as referenced_catalog
from pg_catalog.pg_proc p
join pg_catalog.pg_namespace n on n.oid = p.pronamespace
join pg_catalog.pg_depend d on d.refclassid = 'pg_catalog.pg_proc'::regclass
                           and d.refobjid = p.oid
where n.nspname = 'public'
  and p.proname = 'provision_approved_farm'
  and pg_get_function_identity_arguments(p.oid) = 'uuid, uuid, text';
```

Expected preflight based on the supplied snapshot: migration history ends at `202612310006`; the old three-argument provisioning RPC exists; the approval claim tables are absent. Verify those expectations. Migration 007 checks the RPC argument names and UUID result. Migration 001 replaces that same signature in place. Migration 004 uses `DROP FUNCTION` without `CASCADE` to replace the transitional overload; unexpected dependencies must stop the rollout and roll back migration 004.

## Exact migration sequence

After an approved backup/recovery check and a clean preflight, use the project migration workflow in timestamp order:

1. Existing chain through `202612310006_deny_client_access_application_intake.sql` (already recorded by the supplied hosted snapshot).
2. `202612310007_verify_legacy_provision_rpc.sql` — checks the expected legacy function's argument names and UUID result, without changing it.
3. `202612310008_guard_staff_invitation_revoke.sql` — prevents revoking invitations while Auth dispatch is pending.
4. `202701010001_atomic_onboarding_and_farm_admin.sql` — installs status/payment RPCs and the initial approval-claim schema/functions.
5. `202701010002_cast_payment_review_decision.sql` — applies exact-cent validation and the explicit enum cast.
6. `202701010003_recoverable_owner_approval_claims.sql` — adds recoverable claim states and private history.
7. `202701010004_guard_invitation_release_and_provision_tokens.sql` — adds confirmed-outcome tracking and the five-argument current-token provisioning contract.
8. `202701010005_harden_owner_approval_claim_recovery.sql` — prevents unsafe invited-claim release/reopen and rechecks eligibility before dispatch.

Do not mark a failed migration as applied. Pause approval, payment-review, invitation and provisioning operations before migration 001 and keep them paused through the sequence and API rollout. If migration 007 fails its prerequisite check, stop and compare the schema with the preflight. Migration 001 preserves the old function identity/result while replacing its body. Migration 004 changes to the final signature atomically; if it fails, the prior transitional RPC remains. Keep operations paused after any failure until the exact schema state is reconciled. Never rerun by deleting migration ledger rows.

## Post-apply verification

The following queries verify expected local objects and execution access after the complete sequence. They are not evidence until run against the authorized target.

```sql
select to_regprocedure('public.review_farm_application(uuid,uuid,public.farm_application_status,text)') as application_review,
       to_regprocedure('public.submit_application_payment(uuid,uuid,numeric,text,text,text,text)') as payment_submit,
       to_regprocedure('public.review_application_payment(uuid,uuid,uuid,text,text)') as payment_review,
       to_regprocedure('public.claim_application_approval(uuid,uuid,text)') as owner_claim,
       to_regprocedure('public.begin_application_owner_invitation(uuid,uuid,uuid)') as invitation_begin,
       to_regprocedure('public.record_application_owner_invitation(uuid,uuid,uuid,uuid,boolean)') as invitation_record,
       to_regprocedure('public.release_application_approval_claim(uuid,uuid,text)') as claim_release,
       to_regprocedure('public.provision_approved_farm(uuid,uuid,uuid,uuid,text)') as farm_provision,
       to_regprocedure('public.provision_approved_farm(uuid,uuid,text)') as legacy_provision;

select has_function_privilege('anon', 'public.review_farm_application(uuid,uuid,public.farm_application_status,text)', 'EXECUTE') as anon_can_review,
       has_function_privilege('authenticated', 'public.review_farm_application(uuid,uuid,public.farm_application_status,text)', 'EXECUTE') as authenticated_can_review,
       has_function_privilege('service_role', 'public.review_farm_application(uuid,uuid,public.farm_application_status,text)', 'EXECUTE') as service_role_can_review,
       has_function_privilege('anon', 'public.provision_approved_farm(uuid,uuid,uuid,uuid,text)', 'EXECUTE') as anon_can_provision,
       has_function_privilege('authenticated', 'public.provision_approved_farm(uuid,uuid,uuid,uuid,text)', 'EXECUTE') as authenticated_can_provision,
       has_function_privilege('service_role', 'public.provision_approved_farm(uuid,uuid,uuid,uuid,text)', 'EXECUTE') as service_role_can_provision;

select nspname, nspacl
from pg_catalog.pg_namespace
where nspname in ('public', 'private');

notify pgrst, 'reload schema';
```

Require every expected `to_regprocedure` result except `legacy_provision` to be non-null; require legacy to be null. Require anon/authenticated execution to be false and service-role execution true for privileged RPCs. Inspect ACLs for all functions in the contract map. Confirm `public` is exposed by PostgREST and `private` is not exposed. `NOTIFY` invalidates PostgREST's cache but does not substitute for installing definitions or grants. After the reload, verify RPC resolution through the API and inspect Supabase logs for the schema reload.

## Application-review regression procedure

The existing API test `platform admin updates an allowed application status through the atomic RPC` checks the route's RPC name and argument names. The pgTAP onboarding suite verifies status transition, audit atomicity, payment verification/rejection, and service-role privileges. Both suites are local tests; pgTAP has not been executed.

After authorized migration application, use a disposable/reviewed application record that has no farm. Verify: (a) an authenticated platform admin submits a valid transition and receives the updated application; (b) audit history contains the exact before/after status; (c) an invalid transition is rejected without changing status or adding an audit event; (d) payment review calls the matching RPC and only a submitted payment can be verified/rejected; (e) an application with a verified payment can reserve one current claim and invite; (f) repeated requests do not send a second invitation and completed provisioning returns the same farm; (g) anon/authenticated direct RPC execution is denied. Compare pre/post row counts and content fingerprints for applications, payments, farms, and memberships with the captured preflight. Do not use a real applicant or payment as a test fixture.

For duplicate-payment concurrency, in a separate disposable test only, issue the same application ID and exact reference from two independent service-role sessions at the same time. Expect one committed payment and audit event and one unique-conflict response; this expectation follows the application row lock and existing `(application_id,payment_reference)` unique constraint but has not been exercised under concurrent PostgreSQL sessions. Do not use a hosted applicant/payment for this test.

## Limitations and stop conditions

- Hosted execution is blocked in this workspace: `supabase` CLI is not installed and there is no local linked project reference. The target project reference/name/region in the request are user-supplied, not independently verified. No hosted migration status, catalog dependency query, backup/recovery path or migration was verified here. Do not apply until an authorized operator verifies the exact project, full migration history, function dependencies and recoverability.
- Hosted migration history and the legacy function signature are supplied read-only findings, not independently re-queried facts in this work.
- No hosted migrations, schema-cache notification, Auth invitation, or production record operation was performed.
- PostgreSQL 17, pgTAP, transaction locks, Supabase Auth marker persistence, and PostgREST resolution remain unverified here.
- Existing approved farms remain as-is. The new claim table does not infer legacy claim tokens or manufacture completed history for them.
- A migration ledger/schema mismatch, unexpected function dependency, mismatched application/payment columns or enum labels, or invalid existing data is a stop condition. Prepare another reviewed migration; do not delete/overwrite production records or bypass constraints.
