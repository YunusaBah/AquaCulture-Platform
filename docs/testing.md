# Testing

Run from the repository root:

```powershell
npm test
npm run lint
npm run build
npm --prefix apps/api audit --audit-level=high
npm --prefix apps/web audit --audit-level=high
```

The API suite uses Node's built-in test runner and covers route authentication plus pure calculation tests for feed package normalization, FIFO selection/insufficient stock and exact cent allocation. This milestone adds unauthenticated-route checks for staff, water-management and dashboard APIs. `npm test` passed all 19 tests; `npm run lint`, `npm run build`, and both API and web dependency audits passed with zero reported vulnerabilities. These checks do not prove database transaction, invite lifecycle or concurrency behavior.

Database contract checks are in `supabase/tests/farm_operations.sql` and `supabase/tests/production_costing.sql`. Run them only against a disposable local Supabase database:

```powershell
supabase start
supabase db reset
supabase test db
```

Do not target the connected AquaCulture project. The Supabase CLI and `psql` are unavailable, and Docker's engine is not running, so pgTAP and SQL execution tests were not run. The 55 production-costing/staff/water SQL assertions are committed but unexecuted. No cloud migration or deployment was performed.

The repository does not currently configure Vitest, Supertest, Playwright or a browser test suite. Frontend workflow tests and database-backed FIFO, rollback, RLS and concurrency tests remain necessary before production use.
