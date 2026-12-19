# Testing

Run from the repository root:

```powershell
npm test
npm run lint
npm run build
npm --prefix apps/api audit --audit-level=high
npm --prefix apps/web audit --audit-level=high
```

The API suite uses Node's built-in test runner and currently covers route authentication plus pure calculation tests for feed package normalization, FIFO selection/insufficient stock and exact cent allocation. In this development pass, `npm test` passed all 18 tests, `npm run lint` and `npm run build` passed, and both npm audits reported zero vulnerabilities. These checks do not prove database transaction or concurrency behavior.

Database contract checks are in `supabase/tests/farm_operations.sql` and `supabase/tests/production_costing.sql`. Run them only against a disposable local Supabase database:

```powershell
supabase start
supabase db reset
supabase test db
```

Do not target the connected AquaCulture project. During the latest development session the Supabase CLI and `psql` were unavailable, and Docker's engine was not running, so pgTAP and SQL execution tests were not run. No cloud migration or deployment was performed.

The repository does not currently configure Vitest, Supertest, Playwright or a browser test suite. Frontend workflow tests and database-backed FIFO, rollback, RLS and concurrency tests remain necessary before production use.
