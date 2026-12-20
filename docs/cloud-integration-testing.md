# Cloud integration testing

AquaCulture can run repository tests and read-only database checks against the existing
AquaCulture Supabase project. Docker and a paid Supabase development branch are not
required for these checks.

## Current safety boundary

The hosted project is a shared development/integration target, not a disposable database.
The current database contains two farm application records. Do not truncate, reset, seed,
or delete project data as part of automated tests.

The cloud foundation smoke test is intentionally read-only. It checks the six foundation
tables, Row Level Security, the five recorded foundation migrations, key uniqueness
constraints, and the restricted `rls_auto_enable` function privilege. It does not verify
the event trigger's enabled state, tags, function body, owner, or fixed search path; those
hosted details were later supplied by the project owner and the disposable local verifier
checks them locally. Its transaction is rolled back. It does not apply migrations or
create test users/farms.

## Configure GitHub Actions

1. Open the AquaCulture-Platform repository on GitHub.
2. Go to **Settings → Secrets and variables → Actions**.
3. Create a repository secret named `AQUACULTURE_SUPABASE_DB_URL`.
4. Set its value to the PostgreSQL connection URI for the AquaCulture project. Obtain it
   from the project's **Connect** dialog. Use the direct connection URI when available,
   or the session pooler URI if your network requires IPv4 compatibility.
5. Never paste the URI into source code, workflow files, issues, or chat.

The workflow `.github/workflows/cloud-foundation-smoke.yml` is manually triggered from
**Actions → AquaCulture Cloud Foundation Smoke Test → Run workflow**. It uses the secret
only in the runner environment and runs the SQL assertions with `psql`.

## Repository checks

Run these locally from the repository root:

```powershell
npm test
npm run lint
npm run build
npm --prefix apps/api audit
npm --prefix apps/web audit
```

These commands do not need Docker or cloud database credentials.

## Migration policy

The cloud project currently records the five platform foundation migrations. The
farm-operations migration is present in the repository but is not yet applied to the
hosted database. Do not run `supabase db push` or apply that migration until it has
received a separate SQL review and its schema, permissions, and operational behaviour
have been validated. Never use the SmartCampus Supabase project for AquaCulture testing.

## Next integration-test stage

After the farm-operations migration is reviewed and approved, add dedicated tests for
the operations schema and RLS using isolated test identities and records with deterministic
cleanup. Until then, keep cloud checks read-only.
