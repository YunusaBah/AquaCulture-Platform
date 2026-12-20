# Testing

Run from the repository root:

```powershell
npm test
npm run lint
npm run build
npm --prefix apps/api audit --audit-level=high
npm --prefix apps/web audit --audit-level=high
```

The API suite uses Node's built-in test runner and covers route authentication plus pure calculation tests for feed package normalization, FIFO selection/insufficient stock and exact cent allocation. Application workflow tests use injected Supabase client doubles to cover application submission, payment review, verified-payment approval, duplicate approval within one API process and invitation cleanup after failed provisioning. These tests do not prove PostgreSQL transaction or cross-process concurrency behavior. The web suite exercises the shared API client, token forwarding, JSON and CSV responses, 401 session clearing, abort signals and development/production URL validation.

The root `npm test` command runs both `apps/api` and `apps/web` suites. The API package does not define an independent lint script; root `npm run lint` runs the frontend ESLint configuration.

Database contract checks are in `supabase/tests/farm_operations.sql` and `supabase/tests/production_costing.sql`. Run them only against a disposable local Supabase database:

```powershell
supabase start
supabase db reset
supabase test db
```

Do not target the connected AquaCulture project. The Supabase CLI and `psql` are unavailable, and Docker's engine is not running, so pgTAP and SQL execution tests were not run. The 55 production-costing/staff/water SQL assertions are committed but unexecuted. No cloud migration or deployment was performed.

There is no browser automation suite. API workflow tests use mock clients, so actual Supabase Auth invitations, transactional approval, RLS, rollback and cross-process race behavior remain unverified locally. The API approval endpoint checks for a VERIFIED application payment before inviting an owner; the existing `provision_approved_farm` RPC remains the database transaction boundary and final guard.
