# Application workflow and security audit

## Scope and verification boundary

The comprehensive review began from commit `5c381c6ad27e1d750beeb8c07bfb6c2e0826a91e`; the current workflow correction review is on `main` at `17495ee5dd9ef9fe61f03bb994757b27bef0057d` plus preserved local changes. It covers the React app, Express routes and middleware, Supabase client setup, migration/RPC contracts, frontend requests, tests, environment rules, CI and project docs. Migrations `202612310007_verify_legacy_provision_rpc.sql`, `202612310008_guard_staff_invitation_revoke.sql`, and `202701010001_atomic_onboarding_and_farm_admin.sql` through `202701010005_harden_owner_approval_claim_recovery.sql` are local and have not been applied to hosted Supabase.

Hosted Supabase was not contacted. No database was created, migration applied, invitation sent, farm account created, Docker started, deployment made, or production record changed. The Supabase CLI is unavailable. Native `psql` 18.4 is installed, but no database was started or connected to; the PostgreSQL 17 Supabase schema, Auth roles/functions and pgTAP environment are absent. PostgreSQL, pgTAP, RLS and migration behavior therefore remain unverified. API tests use mocked Supabase clients unless explicitly described otherwise.

## Architecture summary

- React/Vite serves public application intake, the farm workspace and the platform-admin console.
- `apps/web/src/lib/api.js` is the shared Express client. It reads the current Supabase session for protected requests, uses an HTTPS API origin in production, supports JSON and blob responses, handles abort signals, and does not retry writes.
- Express verifies bearer tokens with Supabase Auth. Admin routes require the trusted `app_metadata.platform_role === 'PLATFORM_ADMIN'` claim. User-editable metadata is not used for platform access.
- The server-only Supabase client is used for public application intake and platform-admin operations. Farm routes use the caller's bearer token, active membership, explicit delegated permissions, and farm-scoped queries/RPCs.
- PostgreSQL migrations provide tenant RLS and transactional operational RPCs. The new draft adds database transactions for onboarding/payment operations, a durable approval claim, and audited farm lifecycle changes.

## Workflow inventory

| Workflow | Current implementation | Audit result |
|---|---|---|
| Public farm application | `POST /api/v1/applications`, Zod validation, five-per-hour intake limiter, server-side insert | Implemented. Email is now trimmed before validation. Rate limits use process memory and are not shared across API replicas. |
| Admin application queue | `GET /api/v1/admin/applications`; status update endpoint | Implemented. Status transitions now use an audited database RPC in the migration draft. |
| Payment recording | Admin form and payment endpoint | Partially implemented at the reviewed commit: insert and application status update were separate database calls. API now calls one transactional RPC in the draft. |
| Payment review | Verify/reject submitted payments | Implemented through a row-locked review RPC; both outcomes are audited and a reviewed payment cannot be changed a second time. Forward migration 002 explicitly casts the validated text decision to the existing enum. |
| Farm owner invitation/provisioning | Admin approval claim, Auth invitation, recorded Auth user, then `provision_approved_farm` | Migration 003 makes the claim resumable and adds an `INVITING` dispatch reservation. The first API request to transition `CLAIMED` to `INVITING` can send; concurrent/retried requests cannot resend. |
| Invitation failure handling | Owner and staff invitation delivery cannot share a PostgreSQL transaction with Auth | Owner retries search paginated Auth users for exact email plus claim-token marker. Staff invitations now send an invitation-ID marker and reconcile exact email plus marker against the pending row. Both flows preserve claims after uncertain outcomes and do not send a second invite or delete an Auth user. Marker persistence remains unverified against local Supabase Auth. |
| Farm administration | Farms table and status enum existed; console lacked tenant/status/audit management | API and console list farms, show audit entries, and request reasoned suspend/reactivate transitions. The database RPC is in the unapplied draft. |
| Farm workspace | Session restore, sign-in/out, workspace, profile, ponds, invitation acceptance | Implemented. A protected 401 clears local auth state. User changes remount workspace state. Suspended farms remain inaccessible. |
| Staff | Owner-managed manager/worker invitations, permission updates, deactivation, revocation, activity | Implemented through owner-checked API and database RPCs. The draft additionally rejects acceptance for suspended farms. |
| Farm operations | Species, stocking, feeding, inventory lots, water quality, changes, mortality, harvest, population, production costs and reports | Frontend routes and methods map to API routes. Write RPCs retain database validation and tenant checks. Financial views are selected only with explicit finance permission. |
| Financial reporting | Cost period, batches, expenses, reconciliation and CSV | `reports.read` does not grant cost endpoints. `financial_reports.read` is separately checked. The permission fallback for general operational reads has been aligned between the API, UI and SQL rules. |
| Request more information | Admin notes exist; no applicant-facing correspondence or resumable state exists | Missing. Do not emulate this by moving an application into an unrelated state or by exposing admin notes publicly. See recommended design below. |
| Fish marketplace | Public website feature card only | Missing. There are no listing, customer, order, reservation, sales or marketplace-admin routes/tables. The public feature text now labels it as planned. |

### Frontend/API mapping reviewed

| UI | API contract |
|---|---|
| Public application form | `POST /api/v1/applications` with farm/applicant/contact fields; no bearer token; `{success,message,application}` response |
| Admin application queue | `GET /api/v1/admin/applications?status=…`; status `PATCH /applications/:id/status`; payments `GET/POST /applications/:id/payments`; review `PATCH /applications/:id/payments/:paymentId/review`; approve `POST /applications/:id/approve` |
| Admin tenant console | `GET /api/v1/admin/farms`; `GET /farms/:farmId/audit`; `PATCH /farms/:farmId/status` with `{status,reason}` |
| Farm setup | `GET /api/v1/farm/workspace`, `GET /ponds`, `PATCH /profile`, `POST /ponds`, `PATCH /ponds/:pondId` |
| Operations and costing | `/api/v1/farm/operations/*`; writes use their documented `POST`, `PATCH` or `PUT` methods and RPC-backed request payloads; CSV expense export is a protected blob GET |
| Staff | `/api/v1/farm/staff/*`; owner mutations map to invitation, cancellation, permission and member-status RPCs; acceptance is tied to the authenticated user in SQL |
| Water and dashboard | `/api/v1/farm/water/*` and `/api/v1/farm/dashboard`; schedule save is PUT, event recording is POST, reports are GET |

## Findings and changes

| Severity | Finding | Resolution / state |
|---|---|---|
| High / release blocker | Payment insertion and `PAYMENT_REVIEW` advancement were separate requests. A failure between them could leave a payment without the expected state change. | New `submit_application_payment` RPC locks the application, validates its state, inserts the submitted payment, advances status and writes an audit event in one transaction. API integration and pgTAP contract cases are prepared. Pending database migration review and execution in a disposable Supabase environment. |
| High / release blocker | The process-local approval set prevented duplicates only inside one Node process. | Removed the set. The draft uses unique application and normalized-email claims in a private RLS-enabled table. The claim, invited Auth user and provisioning state are checked by SECURITY DEFINER functions with empty `search_path`; only `service_role` can execute them. A two-router mock test verifies API coordination; it is not proof of PostgreSQL concurrency. |
| High / operational risk | Invitation delivery and the database claim cannot share one transaction. A timed-out Auth operation could finish after an administrator attempts recovery. | Migrations 003/004 keep INVITING non-releasable and require the exact current claim token plus authenticated admin actor for provisioning. Retries reconcile by exact email and marker or preserve the claim with an operational error. Mocked tests cover retry paths; PostgreSQL/Auth behavior remains unexecuted locally. |
| High / release blocker | `review_application_payment` accepted `p_decision text` then assigned it to `application_payments.status`, an enum column, without an explicit cast. The payment API also accepted fractional cents that the `numeric(12,2)` column could round. | Added `202701010002_cast_payment_review_decision.sql`, preserving RPC signatures and grants while explicitly casting the validated decision and rejecting non-cent amounts at the database boundary. API validation now matches. Added API/pgTAP cases; PostgreSQL execution is pending. |
| High / release blocker | The supplied hosted catalog has a legacy `provision_approved_farm(uuid,uuid,text)`. An earlier plan proposed dropping it before confirming whether local `CREATE OR REPLACE` was compatible. | Inspection shows migration 001 uses the same three input types and UUID result, so it replaces the function in place. Migration 007 checks argument names/result. Migration 004 changes to the final five-argument signature in one transaction. No hosted catalog query or migration application was performed here. |
| High / operational risk | An owner could revoke a `PENDING` staff invitation while its external Auth request was still in flight, leaving a later-created Auth user without a usable invitation. | Added `202612310008_guard_staff_invitation_revoke.sql`: only a recorded `SENT` invite can be revoked, and that transition stays audited. API and pgTAP coverage exists; database behavior has not been run locally. |
| High / operational risk | Staff invitation timeout/provider errors could leave a pending DB row or cancel it even if Auth had already created a user, making retries ambiguous. | API now attaches an invitation-ID correlation marker, reconciles exact email/marker matches, and leaves unmatched pending records blocked with 503 rather than resending or cancelling. The database attach RPC independently checks owner, pending row, email, and membership. Auth marker behavior needs disposable Supabase verification. |
| Medium / security | Body-parser and upstream errors with 4xx status could expose raw framework/database messages through the shared error middleware. | The middleware now uses safe status messages for unmarked errors and excludes parser-generated `expose` messages; application regression test covers malformed JSON. |
| High / operational risk | Automatic deletion of an invited Auth user after provisioning failure could delete a pre-existing identity with no farm membership, and membership lookup failures were ambiguous. | Owner-flow cleanup no longer deletes Auth users. If Auth invitation succeeds but provisioning cannot be confirmed, the claim and user are retained for operator reconciliation. This is safer for identity/data preservation but can leave a pending invite and a blocked claim. |
| High / release blocker | `accept_farm_staff_invitation()` did not join/check farm status. A sent invite for a suspended tenant could be accepted and later gain access if the tenant was reactivated. | Draft replacement accepts only when the farm is `ACTIVE`, checks the user has no existing membership and preserves the email/Auth-user binding. pgTAP assertion is prepared and unexecuted. |
| High / security | Farm RLS intentionally hides inactive farms from ordinary members. API checks that need `farms.status` cannot see a suspended row and may return `FARM_MEMBERSHIP_REQUIRED` instead of `FARM_INACTIVE`. | Confirmed with mocked visibility behavior and inspected `farms_select_access`. Access remains denied; no RLS weakening was made. UI wording may be generic. Platform admins use the trusted admin path to see status. |
| High / previously missing capability | Admin documentation described farm suspension/reactivation, but the console/API did not manage farms. | Added protected farm list, audit history, and reason-required status API/UI. Draft RPC enforces only `ACTIVE ↔ SUSPENDED`, rejects `CLOSED`, serializes updates, and logs status/reason atomically. It is unavailable against a database until the draft is reviewed and applied. |
| Medium | The SQL permission function lets `reports.read` grant non-financial operational reads and lets `financial_reports.read` grant selected stocking/feeding/mortality/harvest/population reads. API/UI had only checked exact keys, producing inconsistent authorization and hidden features. | API and UI now mirror that explicit SQL rule. `reports.read` still cannot satisfy `financial_reports.read`, and finance-only access is limited to the SQL-defined event reads. Mock route tests cover both cases. |
| Medium | Email schemas validated before trimming, rejecting addresses with otherwise harmless surrounding whitespace. | Public, staff and owner invitation schemas now normalize before email validation. Mock tests cover staff and public application behavior. |
| Medium | Owner invitation omitted `SUPABASE_INVITE_REDIRECT_URL`, while staff invitations used it. | Owner invitations now use the same configured callback. Production config requires HTTPS and requires the callback origin to be in the configured CORS origin list. |
| Medium | CI ran API tests and web lint/build but skipped the web test suite. | Added the web test step. The API and frontend test suites remain separate CI steps. |
| Low | Backend 5xx logging included arbitrary exception messages. | Server logs now include status and a code label only; 5xx response bodies remain generic. |
| Medium | The public home page described a working fish marketplace although no ordering implementation exists. | Copy now identifies the marketplace as planned. No marketplace was built in this audit. |

### Application status HTTP 500 investigation

The route `PATCH /api/v1/admin/applications/:applicationId/status` validates the requested status and calls `public.review_farm_application` through Supabase RPC with `target_application_id`, `target_actor_user_id`, `p_status`, and `p_admin_notes`. Those argument names and the `public.farm_application_status` type match the only repository definition, in `202701010001_atomic_onboarding_and_farm_admin.sql`. That migration is committed locally but has not been applied to hosted Supabase. No earlier migration defines this RPC. Therefore, if the deployed API contains this route while the hosted migration is absent or not in PostgREST's schema cache, PostgREST cannot resolve the RPC (normally `PGRST202`), and the previous generic error middleware surfaced it as HTTP 500. The local API has since returned that `PGRST202` and the route now returns a migration/cache readiness response. No hosted request was made as part of this audit.

The route now maps a missing RPC/schema-cache response (`PGRST202`, or PostgreSQL undefined-function `42883`) to HTTP 503 with a migration-readiness message. It maps RPC not-found to 404, invalid transitions to 409, and validation errors to 400, while unexpected errors remain sanitized and are logged using only the error code and operation label. The route still relies on the database RPC for the row lock, state-machine check, status write and audit insert. It does not fall back to separate direct updates. Farm-owner/worker requests are denied by the existing platform-admin middleware, which reads only trusted `app_metadata.platform_role`.

**Deployment requirement:** first perform the read-only catalog/data preflight in [the application workflow release plan](../deployment/application-workflow-release-plan.md). If it matches the supplied snapshot, apply `202612310007_verify_legacy_provision_rpc.sql`, `202612310008_guard_staff_invitation_revoke.sql`, then `202701010001_atomic_onboarding_and_farm_admin.sql` through `202701010005_harden_owner_approval_claim_recovery.sql` in timestamp order through the approved database release process. Verify RPC signatures, ACLs and PostgREST schema cache before enabling approval retries. None was applied during this audit. If the migration ledger and actual objects disagree, stop and reconcile before applying anything.

## Authentication, tenant scope and permission matrix

| Capability | OWNER | MANAGER | WORKER |
|---|---|---|---|
| Farm profile | Owner-only profile update | No | No |
| Manage ponds/staff/invitations | Yes | No | No |
| Read operational areas | Yes | Explicit delegated read keys; `reports.read` grants the SQL-defined general read set | Same explicitly delegated model |
| Write species, stocking, feeding, water, mortality, harvest, population | Yes | Only each explicitly delegated write/manage key | Same per-key delegation |
| Direct production expense/reversal | Yes | `production_cost.write` | `production_cost.write` |
| Read financial reports, prices, feed lots and costs | Yes | Only `financial_reports.read` | Only `financial_reports.read` |
| Change membership permissions/status or invite staff | Yes | No | No |
| Change farm status | No; database column privilege is restricted | No | No |

The canonical delegated keys reviewed in frontend staff controls, API validation and SQL validation are: `ponds.manage`, `species.read`, `species.write`, `stocking.read`, `stocking.write`, `feeding.read`, `feeding.write`, `inventory.write`, `water_quality.read`, `water_quality.write`, `water_quality.manage`, `mortality.read`, `mortality.write`, `harvest.read`, `harvest.write`, `population.read`, `population.manage`, `production_cost.write`, `reports.read`, and `financial_reports.read`. There is no role-based implicit manager/worker grant. Membership must be active. Database RPCs additionally bind resources to the farm and enforce quantities/ownership.

Admin middleware checks only the Auth `app_metadata.platform_role` claim. Farm members cannot update `farms.status` through their authenticated database grant. RLS and the server remain authoritative; hidden UI controls are not security boundaries. Tenant-scoped route tests assert the membership farm ID is used.

## Database integration findings and limits

- The existing chain contains 23 foundation migrations, ending with `202612310006_deny_client_access_application_intake.sql`. Migration 24 checks the legacy RPC prerequisite; migration 25 replaces its implementation in place; migration 29 atomically switches to the final five-argument function. Migration 30 hardens claim recovery.
- Existing `provision_approved_farm` performs farm and sole-owner membership creation in one transaction and checks `PAYMENT_REVIEW`, a verified payment, and the global one-farm-per-user constraint. The draft retains those checks and additionally requires a recorded invitation claim.
- Existing finance-sensitive views/RPCs are separated from operational projections; this review did not weaken those rules. `reports.read` does not imply financial access.
- `farm_applications` and `application_payments` deny direct client access; privileged API workflows use the service-role client after trusted admin authorization.
- Migrations 001 and 002 use explicit `BEGIN`/`COMMIT`, fixed empty search paths for SECURITY DEFINER RPCs, explicit grants/revokes, row locks, tenant status transitions, audit writes and FK support indexes. They do not delete or rewrite historical financial data.
- External Auth invitation sending cannot be committed in the same PostgreSQL transaction as farm creation. INVITING prevents retries from sending another message and cannot be released because a timed-out call could finish later. Auth reconciliation depends on Supabase Auth returning the custom metadata marker; this was not verified against local Auth. Recover an exact marked user or wait for authoritative Auth outcome. A timeout or empty listing is insufficient. Only never-dispatched CLAIMED claims can be released. INVITED claims remain attached to their current Auth identity and same-email retries preserve the original token; legacy released claims whose event history contains an invited user are blocked from automatic reopening. Application status and verified payment are rechecked under the application lock before dispatch.
- Provisioning receives the current claim token and actor ID; after release/reopen, stale workers cannot attach or provision against another generation. SQL row-lock behavior still needs disposable PostgreSQL testing.
- The migration and pgTAP suite have not been run. Do not interpret SQL text or mocked API tests as verified PostgreSQL behavior.

## Tests and release checks

API tests use Node and mocked Supabase clients. They cover first approval, CLAIMED/INVITING/INVITED/COMPLETED/RELEASED states, two router instances, reconciliation after recording failure, unrelated Auth identities, Auth lookup and invite failures, membership conflict, explicit release and non-admin denial, and current actor/RPC arguments, in addition to the existing workflow and tenant authorization cases.

Web tests exercise the API client and token/session behaviors. CI now runs API tests, web tests, web lint and web production build. They do not provide browser automation or real Supabase integration.

Validation run for this audit:

| Check | Result |
|---|---|
| `npm test` | Passed: 84 API tests and 8 web tests (92 total). API tests mock Supabase; no browser session or live Auth email was used. |
| `npm run lint` | Passed. |
| `npm run build` | Passed. Vite reports that the main generated JavaScript chunk is about 519 kB, above its 500 kB advisory threshold. |
| `npm --prefix apps/api audit --audit-level=high` | Passed; zero vulnerabilities. |
| `npm --prefix apps/web audit --audit-level=high` | Passed; no vulnerabilities at high or critical severity. |
| pgTAP / `supabase test db` | Not run: no local Supabase/PostgreSQL test environment was available. The onboarding suite declares `plan(158)` for state transitions, recovery, duplicate payment references, staff invite revocation and privileges. PostgreSQL behavior has not been verified. |
| Hosted smoke workflow | Not dispatched or run. No hosted database was contacted. |

Docker was not started. These results do not establish migration, PostgreSQL, RLS, or concurrency behavior; the migration and SQL contract suite still need execution in a disposable Supabase-compatible environment. `git diff --check` reports no whitespace errors. The existing cloud smoke workflow is explicitly a read-only hosted check and was not dispatched or run.

### Manual end-to-end checklist for a disposable test project

1. Apply all 30 migrations in listed timestamp order only to a disposable local Supabase instance, including migrations 007 and 008 before 001. Verify that migration 001 replaces the legacy provisioning RPC transactionally. Run all pgTAP suites, including `atomic_onboarding_and_farm_admin.sql`; resolve failures before any production review.
2. Submit a valid public application and invalid/malicious variants. Confirm rate limiting, normalized email and that client roles cannot select intake/payment tables.
3. As a trusted platform admin, move the application through payment instructions, submit a payment, reject one payment, submit/verify another, then approve. Confirm the callback URL, one farm, one owner, and audit records. Attempt duplicate approval from two app instances and two admin sessions.
4. Exercise invite timeout/unknown outcome. Confirm a retained claim is visible to an authorized operator and no unrelated Auth identity is deleted. Verify the documented manual recovery procedure before retrying.
5. Sign in as owner, manager and worker. Test browser refresh, token refresh, sign-out, account switch, expired token, missing membership, deactivated membership and suspended farm. Confirm suspended status remains denied even when member RLS hides the farm row.
6. Invite manager/worker with each permission set; verify wrong-email, revoked, expired, already-member and suspended-farm acceptance failures. Test self-permission edits, staff deactivation/reactivation and audit history.
7. For each operations module, create/read records, use invalid IDs/quantities and cross-tenant IDs, and verify database rows remain scoped. Confirm `reports.read` cannot retrieve costs and `financial_reports.read` can retrieve only its farm.
8. Check CSV response content, formula-safe cells and downloaded filename. Verify dashboard operational metrics and finance-only values with both permission types.
9. Verify farm suspension and reactivation require a reason, log actor/status/reason, immediately block member operations and permit access only after an authorized reactivation.
10. Confirm there is no marketplace listing/order UI or endpoint yet; do not enter customer data or real money.

## Marketplace implementation gap and plan

Repository search found only the planned feature card and documentation that ordering is outstanding. There are no marketplace schemas, routes, customer identities, harvest listings, orders, reservations, sales records or admin workflows.

Recommended milestones, without implementing them in this audit:

1. **Publishable harvest inventory:** create farm-scoped listings linked to harvest/batch records; require available quantity, unit/weight basis, species/description, GMD/kg price, location, collection/delivery options, expiry and owner permission. Use a public projection that excludes farm contact/private data and financial cost.
2. **Customer and order boundary:** choose guest checkout with verified contact details or a separate customer Auth profile. Store only needed name/phone/email and delivery/collection details. Use server-side validation, consent, retention rules and no customer-to-farm-member association.
3. **Atomic reservation/order state:** use an idempotent transactional RPC to lock available stock and create order/reservation together. Define explicit states (`PENDING_CONFIRMATION`, `CONFIRMED`, `READY`, `COMPLETED`, `CANCELLED`, `EXPIRED`), release reservations atomically and prevent orders exceeding harvestable available stock.
4. **Farm and platform operations:** add owner order queues, customer status notifications, cancellation/refund/manual-payment handling, GMD sales records and reconciliation, marketplace admin moderation, audit events, tenant RLS, privacy controls and order lifecycle tests.
5. **Pilot readiness:** test collection and delivery coordination across Gambian regions, unreliable connectivity, duplicate requests, stock disputes, payment evidence, refunds and customer support before advertising live ordering.

## Outstanding issues and readiness

- The migration draft must be reviewed and validated against a disposable Supabase-compatible PostgreSQL environment. Until then, the new API routes that call its RPCs are not compatible with the current database schema.
- Add an operator-only, audited resolution/recovery procedure for durable owner-invitation claims stuck in `CLAIMED` or `INVITED` state.
- Implement an explicit request-more-information state and applicant reply channel if required: add a state such as `NEEDS_INFORMATION`, a private admin prompt and a verified applicant response path, explicit legal transitions, audit events and tests. Keep internal notes private. No ad hoc state mutation.
- Current in-memory rate limits do not coordinate multiple API replicas. Add a shared store or edge/API gateway policy before scaling public intake.
- Browser E2E and full database/RLS tests are outstanding; use the manual checklist until a disposable Supabase environment is approved.
- Marketplace ordering is not implemented.

**Readiness:** not ready for controlled end-to-end onboarding against a database. Application/API behavior is covered by mocks, but the database draft is unapplied and unexecuted. It is ready for code review and disposable local database validation, not hosted rollout.
