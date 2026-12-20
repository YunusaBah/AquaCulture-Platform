# Platform administrator application workflow

All routes below require a valid Supabase access token whose trusted `app_metadata.platform_role` is exactly `PLATFORM_ADMIN`. Never set this claim from a public registration form or user-editable metadata.

Base path: `/api/v1/admin`

| Method | Route | Purpose |
|---|---|---|
| GET | `/applications?status=PENDING` | List up to 100 applications, optionally filtered by status |
| PATCH | `/applications/:applicationId/status` | Move an application through an allowed review transition |
| POST | `/applications/:applicationId/payments` | Record a manually received payment reference |
| GET | `/applications/:applicationId/payments` | List private payment records and evidence for administrator review |
| PATCH | `/applications/:applicationId/payments/:paymentId/review` | Mark a submitted payment VERIFIED or REJECTED |
| POST | `/applications/:applicationId/approve` | Resume the approval claim, reconcile/send one owner invite, and atomically provision the farm tenant |
| POST | `/applications/:applicationId/approval-claim/release` | Release a claim only when no Auth dispatch is in flight, with an audited reason |

## Application and payment lifecycle

- `PENDING` can move to `AWAITING_PAYMENT` or `REJECTED`.
- `AWAITING_PAYMENT` can move to `PAYMENT_REVIEW` or `REJECTED`. Payment submission moves an eligible application to `PAYMENT_REVIEW` atomically with payment insertion.
- `PAYMENT_REVIEW` can move to `REJECTED`; approval is a separate operation and requires a verified payment.
- Status transitions are serialized by `review_farm_application` using a row lock. The application update and `APPLICATION_STATUS_CHANGED` audit event commit or roll back together.
- Payment decisions are limited to `VERIFIED` and `REJECTED`. The payment row update and audit event commit together. The database function casts the validated decision to `public.application_payment_status`. Payment amounts must be positive, no more than 100,000,000 currency units, and exact to two decimal places; currency must be three ASCII letters.
- Payment submission is only available through the platform-admin API. The database serializes writes on the application row and the existing unique constraint rejects a repeated payment reference for the same application; the API returns conflict. A different reference is a distinct payment record, and the repository does not specify whether that means an installment or a duplicate receipt. No broader duplicate rule or idempotency key was added. The application `reviewed_by/reviewed_at` columns are updated by this status-changing admin action, but the repository does not formally define whether they mean last status actor or substantive reviewer; payment verification separately records `verified_by/verified_at`.

## Approval safeguards

- A public application never creates an auth account, farm, membership, or dashboard session.
- Payment records are separate from operational farm finance.
- Payment evidence is returned only by an authenticated platform-admin endpoint.
- The approval RPC refuses applications outside PAYMENT_REVIEW and requires at least one VERIFIED payment.
- A private durable claim keyed by application and normalized owner email coordinates concurrent API instances.
- The server sends the owner invitation using `SUPABASE_INVITE_REDIRECT_URL`, records the matching Auth user, and calls the database provisioning RPC. The web callback exchanges the invitation link for a session, allows the invitee to set an initial password, and then opens the farm workspace.
- The database RPC creates the farm, its OWNER membership, marks the application approved, completes the claim, and writes `FARM_PROVISIONED` in one database transaction. Completed replay returns the same farm and does not create another.
- Approval claims progress through `CLAIMED`, `INVITING`, `INVITED`, `COMPLETED`, and `RELEASED`. Only the successful `CLAIMED → INVITING` transition authorizes an Auth invitation call. A retry searches all Auth pages for the normalized email and `user_metadata.aquaculture_approval_claim` marker. An unrelated account, ambiguous result, or missing marker fails closed; it is never attached by email alone. A matching user is checked against farm membership again inside the record/provision RPCs.
- To release a claim, a platform admin sends a reason of 10–500 characters to `/applications/:applicationId/approval-claim/release`. Only `CLAIMED` (dispatch never began and no Auth user is recorded) can be released. Every `INVITED` claim remains bound to its current token and Auth user, whether or not the Auth call's outcome was confirmed. Retrying the same email resumes that generation and can continue provisioning. `INVITING`, `COMPLETED`, and `RELEASED` are rejected. If no exact marked Auth user can be established, leave the claim blocked until the Auth operation outcome is authoritative; a timeout or empty listing does not prove it cannot arrive late. A released generation whose history records an Auth user cannot be reopened automatically; it requires restricted manual reconciliation. Release preserves Auth users and records actor, reason, and generation in private history.
- The API reserves `CLAIMED → INVITING` only after the database rechecks under the application row lock that the application remains `PAYMENT_REVIEW` and still has a `VERIFIED` payment. A status/payment change between claim creation and dispatch therefore leaves the claim `CLAIMED`; no Auth call is authorized. The claim token must still match the current generation.
- A deferred database constraint enforces exactly one owner membership at commit.
- Each auth user can belong to only one farm.
- The server checks the admin claim before using its service-role client.
- Service-role credentials must remain server-side.
- The API approval route and database RPC both require `PAYMENT_REVIEW` plus at least one `VERIFIED` payment. Provisioning also requires the recorded `INVITED` claim, exact current claim token, current platform-admin actor, and no existing farm membership.
- Auth invitation delivery cannot join the PostgreSQL transaction. An uncertain invite/provisioning result leaves a retained claim for operator reconciliation. Migration 004 refuses to release `INVITING`; this prevents a late Auth response from being attached to a newly reopened claim. If a matching marked user exists, retry records it and resumes provisioning. If no safe match exists, keep the claim blocked. Never delete an Auth user as cleanup.
- Status/payment/claim/dispatch/record/release/provision RPCs are executable by `service_role`; farm clients do not receive direct execute privileges. The API admin router checks trusted `app_metadata.platform_role` before using its server-only client. The actor UUID passed to the service RPC is taken from the authenticated request, never request body data.

## Recovering an `INVITING` claim

Retry the approval through the authenticated platform-admin API. The API lists Auth users page by page and matches both the normalized claimed email and the claim-token metadata marker. A single exact match is then checked by the database for email and existing farm membership and can resume provisioning. The API never sends a second invite from `INVITING`.

If Auth listing fails, no exact marked user is found, or multiple candidates appear, stop retries and leave the claim unchanged. Do not release it: the original Auth request may still complete after a timeout or process interruption. Escalate through the restricted database/Auth operator channel; inspect only application ID, state, generation, and timestamps in shared operational notes. Keep owner email, claim token, credentials, and Auth responses in approved restricted systems. Release is available only from `CLAIMED` or `INVITED` with a confirmed completed Auth Admin call. A completed farm is replayed from the database as the same farm and owner membership.

## Migration release and verification

After read-only preflight, apply migrations in timestamp order after the existing `202612310006` migration: `202612310007_verify_legacy_provision_rpc.sql`, `202612310008_guard_staff_invitation_revoke.sql`, `202701010001_atomic_onboarding_and_farm_admin.sql`, `202701010002_cast_payment_review_decision.sql`, `202701010003_recoverable_owner_approval_claims.sql`, `202701010004_guard_invitation_release_and_provision_tokens.sql`, then `202701010005_harden_owner_approval_claim_recovery.sql`. Migration 007 checks the legacy function prerequisite; 001 replaces it atomically. Migration 008 prevents revocation while a staff invitation's external Auth call may still be in flight. Migrations 002–005 are forward corrections; do not edit already-applied migrations. Migration 005 retains current function signatures and grants while correcting release/reopen rules and dispatch eligibility. Provisioning takes `(target_application_id, target_claim_token, target_owner_user_id, target_actor_user_id, target_slug)`. From the approved release checkout, inspect and preview the target first:

```powershell
supabase migration list --remote=<AQUACULTURE_PROJECT_REF>
supabase db push --dry-run --remote=<AQUACULTURE_PROJECT_REF>
```

Only after approval, and only if the preview contains the exact approved migrations, apply interactively:

```powershell
supabase db push --remote=<AQUACULTURE_PROJECT_REF>
```

Do not use `--yes`, `--include-all`, or migration repair for this release. CLI v2 uses `--linked` where v3 uses `--remote`; confirm the installed version and target. Keep admin writes paused until the matching API version is deployed. Verify the RPC identity arguments, fixed search path, SECURITY DEFINER flag and grants. If PostgREST has not refreshed its function cache after commit, issue `NOTIFY pgrst, 'reload schema';` in an authorized session, then retest.

Read-only verification queries (run only after the migration is applied):

```sql
select p.oid::regprocedure as signature,
       pg_get_function_arguments(p.oid) as arguments,
       pg_get_function_result(p.oid) as result_type,
       p.prosecdef as security_definer,
       p.proconfig as settings,
       pg_get_userbyid(p.proowner) as function_owner
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname = 'review_farm_application';

select has_function_privilege('anon',
         'public.review_farm_application(uuid,uuid,public.farm_application_status,text)', 'EXECUTE') as anon_exec,
       has_function_privilege('authenticated',
         'public.review_farm_application(uuid,uuid,public.farm_application_status,text)', 'EXECUTE') as authenticated_exec,
       has_function_privilege('service_role',
         'public.review_farm_application(uuid,uuid,public.farm_application_status,text)', 'EXECUTE') as service_role_exec;

select p.oid::regprocedure as signature,
       pg_get_function_arguments(p.oid) as arguments,
       pg_get_functiondef(p.oid) like '%p_decision::public.application_payment_status%' as explicit_enum_cast
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname = 'review_application_payment';
```

Expected status RPC results: one function, SECURITY DEFINER, fixed empty search path, and EXECUTE only for `service_role`. The payment query should show the explicit enum cast in the function body.

For behavioral verification, use a disposable database and newly-created application/payment/Auth fixtures. Do not use existing farm applications. Test an allowed transition and its audit row, a skipped transition with unchanged status/no audit, payment verify/reject and invalid decisions, no cross-application payment review, same-claim replay, one-time dispatch reservation, matching-marker recovery, refusal of unrelated existing Auth accounts, release/reopen generation, claim history, completed provisioning replay, and anonymous/authenticated EXECUTE denial. The SQL test suite has not been executed on this machine because PostgreSQL/pgTAP tooling is unavailable. Mocked tests do not establish PostgreSQL locks or Auth metadata behavior.

## Operational setup

A platform administrator must be provisioned by a trusted operator through Supabase Auth app metadata. Do not expose an endpoint that lets users assign themselves the platform role. Configure the API's Supabase URL, publishable key, and secret key in the deployment environment.

The payment endpoint records a payment reference and optional evidence URL; it does not verify money automatically. An administrator must independently inspect the payment and explicitly mark it VERIFIED. Marketplace checkout/payment is not part of this workflow.
