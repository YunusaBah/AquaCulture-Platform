# Testing

Run the local application checks from the repository root:

```powershell
npm test
npm run lint
npm run build
```

The API suite uses Node's test runner with Supabase client doubles. It covers verified identity, administrator email and metadata checks, authorized and inactive staff, protected farm endpoints, single-farm staff management, API route retirement, and workspace bootstrap behavior. The web suite covers accessible feedback, public page structure, private workspace navigation, and existing operational UI contracts.

Database contract tests live in `supabase/tests`. Run supported operational SQL tests only against a disposable local Supabase instance. This repository does not include a verified hosted migration ledger snapshot. Do not use the hosted project URL for tests and do not infer migration status from local filenames.

No hosted database queries, migrations, Auth-user changes, or production operations are part of the local test workflow. SQL/pgTAP execution requires a local Supabase CLI and Docker engine; if unavailable, report those database behavior tests as not run. Node tests using mocks do not establish PostgreSQL RLS, grants, or transaction behavior against a real database.
