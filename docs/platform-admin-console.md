# Platform administrator console

The React administrator workspace sign-in is served at `/control/sign-in` and is omitted from public navigation. It supports password sign-in, application queues, application review, payment-reference recording, payment verification/rejection, farm approval with an owner invitation, farm lifecycle/audit review, and marketplace moderation.

## Required web environment

Create `apps/web/.env` from `apps/web/.env.example` and set:

- `VITE_API_BASE_URL`: local API origin, normally `http://localhost:5000`.
- `VITE_SUPABASE_URL`: the dedicated AquaCulture Supabase project URL.
- `VITE_SUPABASE_PUBLISHABLE_KEY`: the project's publishable key.

Set the API's server-only `SUPABASE_INVITE_REDIRECT_URL` to the exact web callback URL, normally `https://<web-origin>/auth/callback`, and allow that URL in Supabase Auth's redirect URL configuration. The callback completes the Supabase invitation session, lets the invitee set an initial password using `auth.updateUser`, and then takes the user to `/farm`. The API validates the callback origin against `CORS_ORIGIN` in production.

Only the publishable key belongs in the browser. Never expose the Supabase secret/service-role key to Vite or browser code.

## Provisioning the first platform administrator

There is deliberately no public administrator registration or role-assignment endpoint.

1. A trusted operator creates or invites the initial administrator through Supabase Authentication.
2. The operator assigns the trusted application metadata claim `platform_role: PLATFORM_ADMIN` to that user using a trusted Supabase administrative process.
3. The user signs in at `/control/sign-in`.
4. The API independently validates the access token and checks the signed `app_metadata.platform_role` claim before any administrator route uses its server-side privileged client.

Do not put the role in `user_metadata`; users can edit that metadata. Do not expose the service-role/secret key to the browser. Keep a controlled record of who has administrator access.

## Review workflow

- New applications start as `PENDING`. Allowed status changes are `PENDING` → `AWAITING_PAYMENT` or `REJECTED`, `AWAITING_PAYMENT` → `PAYMENT_REVIEW` or `REJECTED`, and `PAYMENT_REVIEW` → `REJECTED`. Status changes use `review_farm_application`, which locks the row, validates the transition, updates the status/reviewer fields, and inserts an audit event in one transaction.
- A payment reference may be recorded while the application is `AWAITING_PAYMENT` or `PAYMENT_REVIEW`. `submit_application_payment` inserts it, moves the application to `PAYMENT_REVIEW`, and writes an audit event atomically.
- A submitted payment must be independently checked outside the platform before it is marked `VERIFIED` or `REJECTED`. The payment review RPC accepts only these decisions and updates the payment plus audit event atomically. Migration `202701010002_cast_payment_review_decision.sql` explicitly casts the validated decision to the enum and rejects amounts with fractional cents.
- Farm approval requires `PAYMENT_REVIEW` and at least one verified payment. The claim states are `CLAIMED`, `INVITING`, `INVITED`, `COMPLETED`, and `RELEASED`. The API reserves `CLAIMED → INVITING` before calling Auth; retries cannot dispatch again. The invitation includes the claim token in `user_metadata.aquaculture_approval_claim`; this user-editable field is only a correlation marker and never grants a role or permission. Recovery searches every Auth user page for an exact normalized email and marker, records one matching user, and rejects unrelated or ambiguous accounts. Database RPCs repeat email and membership checks.
- The Auth email step is external to PostgreSQL. A platform admin can release only `CLAIMED` claims, using a 10–500 character reason at `POST /api/v1/admin/applications/:applicationId/approval-claim/release`. `INVITING`, every `INVITED` claim, and `COMPLETED` are rejected because an Auth user may already exist or the invitation outcome may be uncertain. Retrying an `INVITED` claim with the same email preserves its token, generation, and Auth user association so provisioning can resume. Previously released claims whose history records an Auth user are blocked from automatic reopening and require restricted manual reconciliation. Claim generations and transitions remain in private history. Auth users are never deleted.
- The API returns HTTP 503 if a required workflow RPC is missing from PostgreSQL or the PostgREST schema cache. Do not work around it with direct table updates.
- Farm administrators can list farms, inspect recent audit entries, and request reasoned `ACTIVE` ↔ `SUSPENDED` transitions. `CLOSED` farms are not changed by these controls.

The console does not expose private payment evidence publicly. Marketplace payment processing is not part of this onboarding workflow.

## Database release dependency

The RPC workflows depend on `202612310007_verify_legacy_provision_rpc.sql` and `202612310008_guard_staff_invitation_revoke.sql`, followed by migrations `202701010001_atomic_onboarding_and_farm_admin.sql` through `202701010005_harden_owner_approval_claim_recovery.sql`, after the existing chain through `202612310006_deny_client_access_application_intake.sql`. Migration 007 checks the reported legacy provisioning function; migration 001 replaces it atomically. Migration 008 prevents revoking invitations while Auth dispatch may still be in flight. Keep approval/payment actions paused across migration 001 through the matching API rollout. See [the application workflow release plan](deployment/application-workflow-release-plan.md) for preflight and stop conditions.

After migration, verify the function signature and EXECUTE grants, then confirm the PostgREST cache sees the RPC. If the project does not automatically refresh its schema cache after DDL, run `NOTIFY pgrst, 'reload schema';` from an authorized SQL session after commit. Never apply these migrations to a hosted project without the approved release procedure and a reviewed dry run.
