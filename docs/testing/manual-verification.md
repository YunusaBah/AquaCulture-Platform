# AquaCulture Platform manual verification runbook

The dedicated Supabase database foundation has been applied. This runbook covers local checks and the next safe end-to-end test pass.

## 1. Synchronize and install

On Windows PowerShell:

```powershell
cd C:\Users\kebba\Desktop\AquaCulture-Platform
git status --short
git fetch origin
git switch feat/platform-foundation
git pull --ff-only origin feat/platform-foundation
npm install --prefix apps/api
npm install --prefix apps/web
```

Do not pop the old setup stash. Keep it as a backup until the new branch has been manually accepted. If GitHub is temporarily unreachable, do not reset or overwrite local changes; retry fetch when the connection is restored.

## 2. Automated checks

```powershell
npm test --prefix apps/api
npm run lint --prefix apps/web
npm run build --prefix apps/web
```

Expected: all API tests pass, ESLint reports no errors, and Vite creates `apps/web/dist`.

## 3. Public website

Start the frontend:

```powershell
npm run dev --prefix apps/web
```

Open the local Vite URL printed in the terminal (normally `http://localhost:5173`).

Verify:
- Landing page renders without a blank screen or console errors.
- Navigation links move to Platform, How it works, and Farm registration.
- Layout remains usable at desktop and narrow/mobile widths.
- Required application fields prevent an empty submission.
- Optional farm description can be left blank.
- Submitting without the API running displays a useful error rather than crashing.
- The page clearly states that an application does not grant dashboard access.

## 4. API health and validation

In a second PowerShell window:

```powershell
cd C:\Users\kebba\Desktop\AquaCulture-Platform\apps\api
npm run dev
```

In a third PowerShell window:

```powershell
Invoke-RestMethod http://localhost:5000/api/v1/health/live
Invoke-RestMethod http://localhost:5000/api/v1/health/ready
```

Verify unknown routes return 404 and protected admin routes return 401 without a bearer token:

```powershell
try { Invoke-RestMethod http://localhost:5000/api/v1/admin/applications } catch { $_.Exception.Response.StatusCode.value__ }
```

## 5. Supabase foundation verification

The target is the dedicated project `YunusaBah_AquaCulture_Platform`, ref `mmlvgqdfbvkwynyumxeo` (recorded from prior project verification; not rechecked in this local-only review). The recorded applied foundation migrations are `202612180001` through `202612180005`; this does not mean the later onboarding migrations `202701010001` through `202701010005` are applied. The supplied migration-history snapshot ends at `202612310006`. Prior verification recorded:
- All six expected public tables exist: `farm_applications`, `farms`, `farm_memberships`, `ponds`, `audit_logs`, and `application_payments`.
- RLS is enabled on all six tables.
- The five foreign-key support indexes from migration 004 exist.
- The project owner later supplied hosted verification that `ensure_rls` is enabled for `ddl_command_end` table creation tags, calls `public.rls_auto_enable()` owned by `postgres`, and that direct EXECUTE is limited to `postgres` and `service_role` (denied to `PUBLIC`, `anon`, and `authenticated`). This runbook did not independently query the hosted catalog. The recovered function and local-only bootstrap are documented in `docs/database-audit.md`.
- Supabase security checks reported no warning-or-higher security findings after migration 005.

No farm/application/payment test data has been created yet.

Before end-to-end onboarding tests:
- Keep `SUPABASE_SECRET_KEY` (or service-role key) server-side only; never add it to Vite variables, commit it, or paste it into chat.
- Provision a platform administrator through a trusted operator using Supabase Auth `app_metadata.platform_role=PLATFORM_ADMIN`. Never use user-editable metadata for this claim.
- Use dedicated test identities and non-production payment references only. Do not send real money.

Then test the complete workflow:
1. Submit a farm application from the public page.
2. Confirm it appears in the administrator application list.
3. Move it from PENDING to AWAITING_PAYMENT.
4. Record a manual payment reference.
5. Retrieve the payment record through the protected administrator payment-list endpoint.
6. Independently verify the payment outside the application, then mark it VERIFIED.
7. Approve the application with the intended owner email.
8. Confirm the owner invitation is correlated to the exact claim token and the farm plus sole OWNER membership are created.
9. Repeat approval with the same email and confirm it returns the existing farm without sending a duplicate invitation.
10. Simulate an uncertain Auth result and confirm retry does not resend while the claim is `INVITING`; an unrelated same-email Auth identity must not be attached.
11. For an abandoned claim only, use the platform-admin release endpoint with a reason and inspect claim history before starting a new generation. Never delete an Auth account to clear the claim.
12. Confirm the application is APPROVED and an ordinary authenticated user cannot call administrator endpoints.
13. Confirm an owner cannot change farm status, slug, or application association through the farm-profile update grant.
14. Confirm each user can belong to only one farm and each farm has exactly one owner.

## Known scope boundary

This milestone delivers the public farm application intake, manual payment review/provisioning API foundation, and database tenant foundation. It does not yet deliver the full farm operations dashboard (ponds, stocking, feeding, water quality, mortality, harvest, inventory, finance, tasks) or the customer marketplace checkout. Those are later modules after this foundation passes local and end-to-end manual verification.
