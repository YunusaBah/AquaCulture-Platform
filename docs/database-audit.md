# Database migration and costing audit

Audit date: 2026-12-20. Scope: the complete local 30-migration chain, including the original foundation and local forward corrections. Review was static against repository SQL and supplemented by user-supplied read-only hosted findings. The hosted Supabase database was not contacted or changed, and no migration was applied.

## Findings and changes

| Severity | Finding | Status |
| --- | --- | --- |
| High | `get_production_cost_period` in `202612230001_production_reconciliation_reports.sql` authorized with `reports.read`, exposing financial ledger aggregates to staff without finance permission. | Fixed in `202612250001_financial_report_authorization.sql`; original migration preserved. Regression cases added in `supabase/tests/production_cost_authorization.sql`. |
| High | The historical batch backfill can leave `cost_complete=true` when legacy feeding or population events were never allocated to that batch's cost ledger. | Fixed conservatively in `202612260001_mark_unreconciled_historical_batches.sql`: affected batches are marked incomplete; source events and recorded amounts are preserved. |
| Medium | The earlier completeness correction and manual-feed trigger treated a pond-level event as affecting every older cohort, even when an explicit batch ID or allocation row named a single cohort. Costed RPCs could also allocate events dated before a cohort's stocking date. | Corrected in `202612270001_correct_historical_cost_scoping.sql`. Explicit batch/allocation links now scope the affected cohort; unallocated legacy events still conservatively apply to eligible cohorts by pond/species and event date. Costed feeding, mortality, and harvest now exclude future cohorts and reject explicit pre-stock targets. Existing flags are recomputed from source evidence without changing financial values. |
| Low | The original eleven-argument `receive_feed_lot` overload retained default `PUBLIC` execute after a later overload was restricted. Its body still enforced authenticated membership and `inventory.write`, but the ACL was broader than intended. | Corrected by revoking `PUBLIC` and `anon` and retaining `authenticated` execution in `202612270001_correct_historical_cost_scoping.sql`; added an ACL regression assertion. |
| Medium | Finance rows can be read directly through the caller-scoped cost reconciliation and batch cost views if the caller has finance table access. The newer financial RLS policies and explicit financial capability checks are consistent with that design. | No additional exposure found in the reviewed definitions; verify grants/RLS against the target Postgres version before production use. |
| Medium | Child-side foreign-key indexes are incomplete for several high-volume relationships, including costing allocation/event references and water-change schedule references. Some parent keys have indexes, but indexes whose leading columns differ do not cover all FK checks. | Not changed in this authorization-focused patch. Add reviewed indexes in a separate migration after workload and lock impact review. |
| Medium | Backdated feeding/mortality/harvest operations are applied against current lot/batch state. The schema preserves the supplied event timestamp, but the routines do not replay later events or restate subsequent cost allocations. A late record can therefore leave historical FIFO and cohort cost chronology inconsistent even when the current balance is nonnegative. | Remaining integrity risk. Require chronological operational entry or design an auditable replay/restatement process before relying on retrospective records. |
| Medium | Proportional multi-batch feed and per-fish mortality/harvest cost use cent rounding with a final-feed-allocation remainder adjustment; mortality/harvest round each batch's proportional share independently. Reconciliation views expose variances, but do not enforce zero-variance ledger invariants. | Requires behavioral tests for multi-cohort and repeated partial mortality/harvest, especially penny-level drift. |
| Medium | Legacy population RPCs and pooled feed inventory RPCs are revoked by later migrations, while the new batch costing RPCs write source events, allocations, and ledger rows transactionally. Direct writes to costing ledgers are revoked from API roles. | Static privilege review only; rollback and concurrent execution remain unverified without PostgreSQL. |
| Low | Historical batch backfill creates one batch per stocking event and applies recorded population movement deltas to its live count. Unassignable legacy operational activity has no fully evidenced cohort cost history. | The new correction marks batches affected by unallocated historical feed, mortality, harvest, or population adjustments incomplete. Verify historical data shape before applying to any real dataset. |
| Medium | Migration `202612180005_lock_down_rls_auto_enable_rpc.sql` assumes `public.rls_auto_enable()` already exists. It is not created in the historical migration chain. | Hosted configuration has now been supplied and verified by the project owner: the function and enabled `ensure_rls` trigger exist with the definition and ACL summarized below. A local-only bootstrap and disposable-database verifier are provided in `supabase/bootstrap/`; migration 5 remains unchanged. Full migration replay is still unverified locally. |

## Security and migration review

- All 15 migrations in the reviewed chain contain one explicit `BEGIN` and `COMMIT`. No `CREATE INDEX CONCURRENTLY` or other obvious transaction-prohibited command was found.
- New `SECURITY DEFINER` routines reviewed use `SET search_path=''` and schema-qualified relations. Trigger functions inaccessible to API roles have explicit execution revokes. Public RPCs generally revoke `PUBLIC` and `anon`, then grant only the required role. The period report exception was the authorization predicate, now corrected; the receipt overload ACL is also corrected.
- Cost-bearing base tables have RLS enabled, authenticated direct write privileges are revoked, and later policies use `financial_reports.read`. Cost reconciliation views use `security_invoker=true`; sensitive source projections use permission predicates and base-table direct-select revokes.
- Every farm-owned base table declared in this migration chain is RLS-enabled. Farm-scoped policies resolve membership or an explicit permission; operational tables use a migration loop for RLS and policy creation. Tables without client access (applications, payments, ledger write surfaces) revoke direct client privileges. Views either use invoker RLS or explicit farm permission predicates.
- `get_farm_dashboard` intentionally permits general reports access to operational aggregates while returning financial JSON fields only to owners or callers with `financial_reports.read`. It was reviewed as a separate path and was not changed.
- The reviewed tenant-sensitive RPCs derive the farm from `auth.uid()` and validate pond/batch/farm membership. The cost period RPC also scopes rows by the derived farm and ties batches to the ledger farm.
- API farm routes derive `farm_id` from the authenticated user's active membership. Queries with pond, batch, expense, species, or invitation identifiers also constrain by that farm or call RPCs that repeat the tenant and permission checks. Static route review found no verified cross-farm direct-object-reference bypass.
- Platform-admin API middleware checks the signed `app_metadata.platform_role`; the database uses the same trusted JWT claim. No privilege decision reads user-editable `user_metadata`.
- Owner approval is extended by local forward migrations `202701010003_recoverable_owner_approval_claims.sql`, `202701010004_guard_invitation_release_and_provision_tokens.sql`, and `202701010005_harden_owner_approval_claim_recovery.sql`. Invitation dispatch is reserved in PostgreSQL (`CLAIMED → INVITING`) only after the application is rechecked under row lock for `PAYMENT_REVIEW` and at least one `VERIFIED` payment. Auth users are correlated by exact email plus an `aquaculture_approval_claim` marker. Only undispatched `CLAIMED` claims can be released; all `INVITED` claims stay attached to their token and Auth identity. A previously released generation whose event history records an Auth user cannot reopen automatically. Provisioning requires the current claim token and current authenticated admin actor, so stale workers cannot cross generations. Claim history remains private. Auth marker round-tripping, PostgreSQL lock behavior, and races have not been tested against local Supabase.
- A read-only hosted investigation supplied for this continuation reports migration history through `202612310006` and an existing `public.provision_approved_farm(uuid,uuid,text)`. Inspection of local migrations shows migration 001 uses `CREATE OR REPLACE` with the same three input types and `uuid` result; it does not need to drop the hosted function. Migration 007 verifies argument names and result type. Migration 004 later removes the transitional overload and creates the five-argument token-bound function inside one transaction. This avoids a committed interval with neither implementation. Hosted return type/dependencies were not independently queried and must pass the migration 007 and catalog preflight checks before execution.
- The existing staff cancellation RPC also had an unsafe race: an owner could mark a `PENDING` invitation revoked while its Auth invitation request was still in flight, allowing a later-created Auth user to be detached from its invitation. New migration `202612310008_guard_staff_invitation_revoke.sql` allows revocation only for `SENT` invitations and writes the existing audit event. API and pgTAP regression cases cover refusal of pending revocation and successful audited sent revocation. PostgreSQL execution remains pending.
- Staff invitation delivery now uses an invitation-ID marker and exact email/marker reconciliation against pending rows. Ambiguous or empty Auth lookup keeps the row pending and returns 503; it does not cancel or send a second invitation. The marker is a correlation hint only; the authenticated owner-scoped database RPC still verifies the invitation email and membership eligibility. Supabase Auth marker persistence has not been verified.
- The migrations are ordered by filename dependencies: platform foundation, payment/provisioning, owner update restrictions, foundation FK indexes, RLS event RPC restriction, farm operations, base costing, automated costing, legacy RPC restrictions, reconciliation/reporting, staff/dashboard, financial authorization correction, historical completeness correction, historical cohort-scoping correction, then explicit event allocation validation.
- The authorization correction uses `CREATE OR REPLACE FUNCTION`, reapplies execute grants, and leaves the already-reviewed original migration unchanged. The completeness corrections recompute only `cost_complete`, narrow manual-feed trigger/RPC scope, and limit new costed allocations to batches stocked by event time; they do not delete source rows or change existing recorded amounts. The internal completeness classifier has a fixed empty search path and no execute grants to API roles.
- `202612280001_validate_explicit_event_allocations.sql` replaces only the private completeness classifier and recomputes only `cost_complete`. For explicitly batched mortality and harvest, all allocation quantities must sum exactly to the source event quantity and every allocation must name the event's batch. Missing, short, excessive, null-cost, pre-stocking, or misassigned allocations leave the named cohort incomplete. Misassigned allocation recipients are not marked incomplete solely because an explicit source event names another cohort. Unallocated event behavior remains conservative. The replacement function retains `SECURITY DEFINER`, a fixed empty `search_path`, schema-qualified references, and revoked execution for `PUBLIC`, `anon`, `authenticated`, and `service_role`.
- Static inspection cannot prove all RLS behavior, all transitive grants, or migration success against a specific deployed catalog. Migration `202612180005` assumes the externally provisioned `public.rls_auto_enable()` exists. The recovered hosted definition is recorded below and installed for local replay only by a separate bootstrap; it is not added to the historical migration chain.

## `rls_auto_enable()` prerequisite investigation

Evidence and provenance:

- Searching the repository, all 15 migrations, SQL tests, documentation, and Git history found no function body or event-trigger creation. Migration `202612180005_lock_down_rls_auto_enable_rpc.sql` contains only a transaction and an unconditional revoke from `PUBLIC`, `anon`, and `authenticated`; PostgreSQL requires the function to exist for that migration to succeed.
- Git history supports the dependency: `81b6428` added the revoke only; `2b721b9` says migrations 001–005 had been applied and describes an existing `ensure_rls`; `f773b3b` records that the trigger remained enabled after the revoke. The cloud smoke test checked function ACL, not trigger identity or definition.
- **Hosted observation supplied by the project owner:** `public.rls_auto_enable()` is a `SECURITY DEFINER` event-trigger function with fixed `search_path = pg_catalog`, owned by `postgres`; enabled event trigger `ensure_rls` runs on `ddl_command_end` for `CREATE TABLE`, `CREATE TABLE AS`, and `SELECT INTO`; function execution is available to `postgres` and `service_role`, not `PUBLIC`, `anon`, or `authenticated`; the owner reports no public tables without RLS. The hosted database was not queried during this work, so these are attributed to the supplied verification rather than independently rechecked facts.
- This is an externally provisioned project helper, not a Supabase built-in and not a project migration. Supabase's [event-trigger guide](https://supabase.com/docs/guides/database/postgres/event-triggers) presents it as optional user configuration. The supplied source now resolves the previously missing implementation evidence.

Local reproduction:

- `supabase/bootstrap/rls_auto_enable.sql` installs the supplied function definition and `ensure_rls` event trigger before migration replay. It is explicitly local-only, requires the disposable database's `postgres` superuser, sets the function owner to `postgres`, revokes `PUBLIC` execution, and grants `service_role` execution when that Supabase role exists. On vanilla PostgreSQL, absent Supabase roles are skipped; this does not simulate Supabase Auth or tenant security.
- `supabase/bootstrap/verify_rls_auto_enable.sql` checks trigger tags/state/target, function owner/SECURITY DEFINER/fixed search path, ACLs for roles present, and creates a uniquely named public table to assert RLS was enabled. Its transaction rolls back the probe. The bootstrap drops/recreates only the same-named event trigger and replaces the helper function, so run it only on a fresh disposable local database, never on hosted or shared databases.
- The standalone function/trigger probe can use native PostgreSQL 18.4, but the project's migration replay requires real Supabase Auth SQL objects. The full local-only stack/bootstrap sequence and exact commands are in **Local database test stages and machine limits** below. Do not use `supabase link`, `--remote`, a remote URL, or `cloud_foundation_smoke.sql`.
- Supabase's Postgres image includes its own role/schema/function/extension initialization (the upstream [Postgres image Auth initialization](https://github.com/supabase/postgres/blob/develop/migrations/db/init-scripts/00000000000001-auth-schema.sql) includes `auth.uid()`), while Auth service migrations provide the rest of Auth's schema behavior, including JWT helpers such as `auth.jwt()`. The project foundation migration calls both `auth.uid()` and `auth.jwt()`, so a database-only container is not sufficient evidence for migration replay. Use the actual local Supabase stack, then inspect the catalog for `anon`, `authenticated`, `service_role`, `auth.users`, `auth.uid()`, `auth.jwt()`, required extensions, and expected grants before replay. Native PostgreSQL 18.4 lacks these Supabase objects and is one major version above the project's PostgreSQL 17 target. Do not add hand-written substitutes for Auth functions or describe SQL-set request claims as Auth-issued tokens.

Security and remaining risks:

- This trigger only enables RLS on matching tables in `public`. It does not create policies, grant/revoke table access, or enforce tenant isolation. No policy means ordinary roles are denied rows by default, but the table may become unusable. Table owners and superusers retain normal RLS bypass unless `FORCE ROW LEVEL SECURITY` is separately applied.
- **Fail-open edge:** the recovered function catches `WHEN OTHERS`, writes a log entry, and does not rethrow. If the `ALTER TABLE ... ENABLE ROW LEVEL SECURITY` fails, the `CREATE TABLE` DDL can still succeed without RLS. Thus it is a best-effort safety net, not a guarantee. Keep explicit RLS in every migration and add catalog checks for all public tables; changing this behavior would diverge from the hosted definition and needs separate review.
- The reported absence of public tables without RLS is a snapshot, not proof that the event trigger cannot fail on future DDL. The local verifier covers a simple table-create path only; failures, partition edge cases, role bypass, and tenant policies require separate database tests.
- The event trigger's fixed search path and qualified `pg_catalog` reads mitigate object-shadowing risk. It uses `%I` for identifiers and restricts schema scope to `public`. Migration 5 remains byte-for-byte untouched; no historical migration is inserted or rewritten.

## Local database test stages and machine limits

**Stage 1 — standalone trigger behavior, after approval:** the installed native PostgreSQL 18.4 can test the helper's DDL event mechanics in a newly created disposable database using the two SQL files above. This only checks the trigger function/catalog/security attributes and a public-table RLS flag. It does not validate PostgreSQL 17 compatibility, Supabase Auth/JWT behavior, Supabase role defaults, the whole migration chain, pgTAP, or tenant isolation. The native server currently has no `anon`, `authenticated`, or `service_role`; conditional grants are skipped there.

**Stage 2 — full migration and behavioral verification, after resources and approval:** use the Supabase local stack on PostgreSQL 17 so its real database image, Auth schema/functions, roles and extensions are present. Current [Supabase CLI guidance](https://supabase.com/docs/reference/cli/supabase-config) recommends at least 7 GB RAM to start all services. This machine reports 7.77 GB total but only about 0.41 GB available at the last inspection, so starting the stack now is not safe. The available 5.63 GB disk is not known to meet an official CLI disk minimum; Supabase publishes no exact disk minimum in the reviewed setup instructions, so verify free space and image footprint before proceeding. Prefer a machine with more RAM and disk headroom. Because current `supabase start` applies project migrations, start the services from a disposable temporary work directory containing a copy of `config.toml` but no migrations; then install the helper and invoke `supabase migration up` from this repository. The CLI documents [`supabase test db`](https://supabase.com/docs/reference/cli/supabase-test) as requiring the local stack. SQL tests that set request JWT claims exercise database authorization functions with controlled claims; only an API/Auth flow using tokens issued by local Auth verifies token issuance and validation end to end.

No native database was created and neither bootstrap file was run. Exact commands for the approved future stages are below; commands are documentation only and were not executed:

```powershell
# Stage 1: only after approval to create one disposable native PG18 database.
$pgBin = 'C:\Program Files\PostgreSQL\18\bin'
& "$pgBin\createdb.exe" -h 127.0.0.1 -p 5432 -U postgres aquaculture_rls_probe
& "$pgBin\psql.exe" -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 5432 -U postgres -d aquaculture_rls_probe -f supabase/bootstrap/rls_auto_enable.sql
& "$pgBin\psql.exe" -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 5432 -U postgres -d aquaculture_rls_probe -f supabase/bootstrap/verify_rls_auto_enable.sql
# After reviewing that the disposable database is the only target:
& "$pgBin\dropdb.exe" -h 127.0.0.1 -p 5432 -U postgres aquaculture_rls_probe

# Stage 2: only after approval to install Supabase CLI/start Docker and enough
# memory/disk headroom. This temporary config has the same project_id and ports,
# but no migrations, so stack initialization cannot hit historical migration 5.
$bootstrapRoot = Join-Path $env:TEMP 'aquaculture-supabase-bootstrap'
New-Item -ItemType Directory -Force -Path "$bootstrapRoot\supabase\migrations" | Out-Null
Copy-Item supabase/config.toml "$bootstrapRoot\supabase\config.toml" -Force
Push-Location $bootstrapRoot
supabase start
Pop-Location

# Verify the local target's Auth prerequisites before applying project migrations.
& "$pgBin\psql.exe" -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "SELECT current_setting('server_version'), to_regprocedure('auth.uid()'), to_regprocedure('auth.jwt()'), to_regclass('auth.users'), to_regrole('anon'), to_regrole('authenticated'), to_regrole('service_role');"
& "$pgBin\psql.exe" -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 54322 -U postgres -d postgres -f "$PWD\supabase\bootstrap\rls_auto_enable.sql"
& "$pgBin\psql.exe" -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p 54322 -U postgres -d postgres -f "$PWD\supabase\bootstrap\verify_rls_auto_enable.sql"
supabase migration up
supabase test db `
  supabase/tests/farm_operations.sql `
  supabase/tests/production_costing.sql `
  supabase/tests/production_cost_authorization.sql `
  supabase/tests/production_costing_behavior.sql `
  supabase/tests/historical_cost_completeness.sql
supabase stop
```

The actual commands above require CLI and Docker installation/runtime, neither of which was performed. The full stack's published minimum is 7 GB RAM; the host has 7.77 GB total and only 0.41 GB currently available. Free disk is 5.63 GB, with no verified vendor minimum. Recheck both just before any approval. PostgreSQL 18.4 can be used only for Stage 1 helper testing; the project's configured version is PostgreSQL 17. The temporary bootstrap work directory must reuse the repository's `project_id` and port settings, and must contain no migration files when `supabase start` runs. This is important because current CLI documentation says `supabase start` applies local migrations. Starting in that isolated config gives Auth a chance to initialize before the repo migrations are run. Verify the listed Auth objects before proceeding; if the Auth initialization is incomplete, stop and diagnose rather than hand-creating substitute functions. For current CLI behavior see [Supabase local development](https://supabase.com/docs/guides/local-development/cli-workflows) and the [CLI reference](https://supabase.com/docs/reference/cli/supabase-test). `supabase test db` requires `supabase start`; it runs `pg_prove` in a container. No hosted endpoint or credentials are used in these local commands.

## Costing logic review

- Feed receipts normalize `g` and `lb` to `kg` and keep `litre` separate. FIFO selection filters by farm, feed identity/formulation/pellet size, normalized unit, available quantity, and purchase time, then locks eligible lots in deterministic purchase-time/id order.
- Feed consumption and cost allocation run in one transaction. Insufficient compatible inventory raises an exception, rolling back event, lot consumption, and ledger writes. Multiple live batches receive population-weighted quantities/costs; the final batch receives quantity and cost rounding remainder. Explicit-batch feeding targets only that live batch.
- Pond row locking serializes operations for a pond. Lot row locks serialize shared inventory consumption across ponds. No local Postgres load/concurrency test was available to verify deadlock or contention behavior.
- Costed mortality and harvest allocate oldest live cohorts unless an explicit batch is supplied, reduce live quantity and remaining cost, and record event allocations. The final corrective migration excludes cohorts stocked after the event timestamp and rejects an explicit future cohort. Uncosted batches keep null event costs and do not fabricate ledger values. Legacy manual feed marks only the explicitly targeted cohort, or all event-time eligible cohorts when no batch is specified, incomplete.
- Direct production expenses target one open batch and atomically add an expense, ledger row, and remaining batch cost. Reversals are append-only, idempotent by farm/key, reject transferred/closed costs, and create a negative adjustment plus correction record.
- Feed purchases are recorded as inventory lots; only consumed feed is added to production batch cost. Purchase value remains inventory value until consumption, avoiding purchase-plus-consumption double counting in batch costs. The dashboard reports purchases and consumption separately.
- Reconciliation views report feed quantity/value discrepancy and batch expected remaining cost variance. They are diagnostic only; no constraint or deferred trigger rejects inconsistent totals.
- Retrospective records do not replay the ledger, FIFO lot history, or downstream cohort balances. RPCs still validate current live population while accepting timestamps in the past, so out-of-order records after stocking need a replay/restatement policy. Multi-cohort weighted rounding and repeated partial mortality/harvest need SQL execution before claiming cent-exact conservation.
- Conservative completeness assumption: legacy unallocated feed rows have no reliable cohort link, so all batches in the same pond stocked by that date remain incomplete. Unallocated mortality/harvest and adjustments are species-scoped where possible. Because batches have no historical `closed_at`, an unallocated event after stocking may still mark a cohort that had already closed; allocation-backed events are scoped exactly. This favors visible incompleteness over trusting an unsupported cost history.
- Harvest rows retain selling-price inputs and production-cost outputs, but the schema does not calculate or report realized profit/revenue accounting. Batch remaining cost is work in progress; harvested cost is a cost transfer, not profit.

## Database regression suite

`supabase/tests/production_costing.sql` contains 55 existing costing, permissions, views, and schema assertions. `supabase/tests/production_cost_authorization.sql` now contains eleven assertions using isolated fixture users and farms inside a rolled-back transaction, including an explicitly delegated `MANAGER` membership with `financial_reports.read`:

1. `reports.read` alone is rejected by the cost period RPC.
2. A farm owner can read their farm's financial report.
3. An explicitly delegated finance manager with an active membership has the finance permission.
4. That manager can retrieve their farm's financial report.
5. That manager cannot select a pond belonging to another farm.
6. A manager role plus `reports.read` alone remains unauthorized.
7. An authenticated user without a farm membership remains unauthorized.
8. Another farm's owner has no permission on the first farm.
9. Another farm's owner can read only their own farm totals.
10. `anon` has no execute privilege on the protected RPC.
11. `anon` cannot execute the legacy feed receipt overload.

The new assertions are executable pgTAP SQL but were not executed in this audit. The machine has a running native PostgreSQL 18.4 service; `psql.exe`, `pg_ctl.exe`, and `pg_isready.exe` are installed under `C:\Program Files\PostgreSQL\18\bin` but are not on `PATH`. `pg_prove` and the pgTAP extension are absent. `uuid-ossp` is installed and `pgcrypto` is available. The repository's `supabase/config.toml` targets PostgreSQL 17 (database port 54322, Auth enabled). The local PostgreSQL server lacks the Supabase `auth` schema and `auth.uid()`/`auth.jwt()`, the `anon`, `authenticated`, and `service_role` roles, and `public.rls_auto_enable()`. The Supabase CLI and Scoop are not installed. Docker Desktop is installed, but its Linux engine is stopped and unreachable. WSL2 Ubuntu and `docker-desktop` distributions exist but are stopped. At inspection, Windows reported 7.77 GB total RAM, about 0.41 GB available, and 5.63 GB free on C:.

The existing native server was queried only at `127.0.0.1:5432`, in its `postgres` database, for server version and catalog metadata. No existing database was created, dropped, or changed, and no production credentials were read. No `aquaculture_test` database or Supabase stack was created because native PostgreSQL 18 is not compatible with the configured PostgreSQL 17/Supabase prerequisites and the Supabase stack cannot start without its container engine. The full Supabase stack has a published 7 GB RAM recommendation; this machine had less than half a gigabyte available during inspection. No local or hosted migration was executed.

`supabase/tests/farm_operations.sql` declares 24 assertions. `supabase/tests/production_costing.sql` declares 69. `supabase/tests/production_cost_authorization.sql` declares 15. `supabase/tests/production_costing_behavior.sql` declares 23 transactional behavior assertions with isolated fixtures. It exercises normalized FIFO across two lots, exact total and multi-cohort cost allocation, future-cohort exclusion for costed/manual feed, mortality, and harvest, explicit-batch feeding, partial mortality/harvest costing, direct expense posting and idempotent reversal, uncosted manual feeding, explicit manual-feed cohort scoping, and population reconciliation.

`supabase/tests/historical_cost_completeness.sql` contains 32 isolated classifier assertions for explicit/unallocated events, multiple cohorts, event dates before/after stocking, different species, closed batches, allocation coverage, and preservation of financial amounts. Added cases cover complete, missing, partial, excessive, and wrong-batch explicit mortality and harvest allocations; paired controls verify unrelated cohorts remain complete, and repeated classifier runs verify stable results. It simulates the correction's classifier/recomputation over test fixture rows. All SQL suites remain unexecuted. They do not simulate simultaneous sessions; pond/lot locking and rollback under contention still require a separate two-session test. The historical backfill correction should also be run on a sanitized copy of representative pre-costing records before any populated-database rollout.

The six current pgTAP plans declare 321 assertions (24 + 69 + 15 + 23 + 32 + 158). This is the declared plan total, not an executed result. No pgTAP assertion or migration was executed for this local workflow change. The 158-case onboarding suite includes claim idempotency, dispatch reservation and eligibility revalidation, Auth user recording and completed provisioning replay, release/reopen protections, stale-token rejection, retained event history, privileges, duplicate payment-reference rejection, and pending/sent/accepted staff invitation revocation checks. PostgreSQL behavior, transactional locks and real Auth metadata round-tripping remain unverified. `supabase/tests/cloud_foundation_smoke.sql` is a separate catalog smoke script whose header explicitly targets the existing hosted database; it was not run. It is excluded from local pgTAP commands because it is not a pgTAP suite and asserts catalog history specific to its intended database. Do not direct it at a hosted database.

For the exact local bootstrap and replay commands, see **Local database test stages and machine limits** above. Those commands are documentation only; neither native PostgreSQL nor Supabase was started or changed for this review. Do not use the hosted project for these fixture tests.

Do not use the hosted project for these fixture tests.

## Validation performed

- `npm test`: passed for the current local changes: 84 API tests and 8 web tests (92 total). API tests use mocks; no Auth email or database operation was performed.
- `npm run lint`: passed.
- `npm run build`: passed (Vite production build; main JavaScript chunk remains above the 500 kB advisory threshold).
- `npm --prefix apps/api audit --audit-level=high`: passed, 0 vulnerabilities reported.
- `npm --prefix apps/web audit --audit-level=high`: passed, 0 vulnerabilities reported.
- PostgreSQL/pgTAP: not run. Native PostgreSQL 18.4 is installed, but it does not provide the project's configured PostgreSQL 17 plus Supabase Auth roles/schema/functions or pgTAP; no database was started or connected to during this continuation. The Supabase CLI is missing. The 321 planned SQL assertions remain unexecuted cases, not verified behavior.
- Hosted Supabase: not contacted. No migrations were applied.
- API tenant authorization: static review found route queries derive an active membership farm and filter reads/writes by that farm; write RPCs independently resolve membership and validate pond/batch ownership. No verified cross-tenant API bypass was found in reviewed routes.
- Platform administrator checks use the signed `app_metadata.platform_role` claim in both API and database. No `user_metadata`-based platform privilege path was found.
- Current application checks: `npm test` passed (76 API, 8 web), `npm run lint` passed, `npm run build` passed, and both API/web dependency audits passed with zero vulnerabilities.
- Rollout readiness: not ready for controlled production rollout until the migration prerequisite is reproducible, the pgTAP suites and corrected historical classification have been exercised against a disposable Supabase-compatible local database, and the unindexed foreign-key review items are resolved or accepted.

## Exact migration application order

Apply the complete chain in this order to a fresh, isolated database:

1. `202612180001_platform_foundation.sql`
2. `202612180002_payment_and_provisioning.sql`
3. `202612180003_restrict_farm_owner_updates.sql`
4. `202612180004_add_foreign_key_indexes.sql`
5. `202612180005_lock_down_rls_auto_enable_rpc.sql`
6. `202612190001_farm_operations.sql`
7. `202612200001_production_costing.sql`
8. `202612210001_automated_production_costing.sql`
9. `202612220001_restrict_legacy_population_rpcs.sql`
10. `202612230001_production_reconciliation_reports.sql`
11. `202612240001_staff_water_dashboard.sql`
12. `202612250001_financial_report_authorization.sql`
13. `202612260001_mark_unreconciled_historical_batches.sql`
14. `202612270001_correct_historical_cost_scoping.sql`
15. `202612280001_validate_explicit_event_allocations.sql`
16. `202612290001_consolidate_security_policies.sql`
17. `202612300001_revoke_anonymous_farm_views.sql`
18. `202612310001_consolidate_farm_policy_access.sql`
19. `202612310002_index_uncovered_foreign_keys.sql`
20. `202612310003_secure_farm_operational_views.sql`
21. `202612310004_move_privileged_rpcs_private.sql`
22. `202612310005_revoke_trigger_function_execute.sql`
23. `202612310006_deny_client_access_application_intake.sql`
24. `202612310007_verify_legacy_provision_rpc.sql`
25. `202612310008_guard_staff_invitation_revoke.sql`
26. `202701010001_atomic_onboarding_and_farm_admin.sql`
27. `202701010002_cast_payment_review_decision.sql`
28. `202701010003_recoverable_owner_approval_claims.sql`
29. `202701010004_guard_invitation_release_and_provision_tokens.sql`
30. `202701010005_harden_owner_approval_claim_recovery.sql`

For a fresh isolated database, apply all 30 migrations in this order. For a database already at the first 23 migrations, review the seven forward migrations (24–30) and apply them in order through the approved release process. Migration 007 verifies the expected legacy provisioning RPC; migration 001 replaces its implementation in place, and migration 004 transactionally installs the final five-argument signature. Migration 008 closes the pending staff invite revocation race. Migration 005 preserves the current RPC signatures and blocks the confirmed-invite release/reopen mismatch. See [the application workflow release plan](deployment/application-workflow-release-plan.md). This document does not authorize applying SQL to the hosted database.


## Hosted remediation update — 2026-12-19

The earlier validation notes above are a historical snapshot and are superseded by this update. The user explicitly authorized applying the database security remediations and running the transactional test suites against the separate AquaCulture hosted Supabase project.

### Applied remediation migrations

The hosted project now records all 23 migrations through `202612310006`. The five final remediation migrations are:

16. `202612310002_index_uncovered_foreign_keys.sql`
17. `202612310003_secure_farm_operational_views.sql`
18. `202612310004_move_privileged_rpcs_private.sql`
19. `202612310005_revoke_trigger_function_execute.sql`
20. `202612310006_deny_client_access_application_intake.sql`

The preceding migrations 1–18 are listed above. The five remediation versions are ordered after `202612310001_consolidate_farm_policy_access.sql`; their filenames and hosted migration-history versions are aligned.

### Security and performance verification

- All 28 public application tables have RLS enabled.
- All seven farm operational/financial views now use `security_invoker=true` and remain protected by explicit permission-checking helpers in the non-exposed `private` schema. Financial and operational projections remain separate; financial columns were not granted directly on the base tables.
- Public PostgREST RPC signatures remain available through SECURITY INVOKER wrappers. Their privileged implementations were moved into `private`, retain fixed empty search paths, and enforce the existing authentication/farm permission checks. Anonymous execution is denied.
- Direct execution of the internal `private.seed_production_batch()` trigger function is revoked; the trigger continues to execute through its trigger binding.
- `farm_applications` and `application_payments` have explicit deny policies for `anon` and `authenticated`; trusted backend/service-role workflows retain their intended path.
- Zero uncovered public-schema foreign keys remain.
- Supabase security advisor no longer reports SECURITY DEFINER views, authenticated-executable SECURITY DEFINER functions in the exposed public schema, or RLS-enabled tables without policies.
- The remaining security warning is Supabase Auth leaked-password protection being disabled. This is an Auth dashboard setting and must be enabled under Authentication → Settings → Password Security.
- The advisor reports 61 unused indexes. These were not dropped: the project has not yet generated representative production query traffic, and removing potentially useful indexes based only on a low-usage counter would be unsafe. No duplicate AquaCulture public-table indexes were found; the one duplicate reported by catalog inspection belongs to Supabase's managed `auth.custom_oauth_providers` table.

### Hosted database tests

The following transactional pgTAP suites were executed against the AquaCulture hosted database. Each suite wraps fixtures in a transaction and rolls back its changes. The temporary pgTAP extension was removed after the runs.

| Test suite | Assertions | Result |
|---|---:|---|
| `farm_operations.sql` | 24 | Passed |
| `production_costing.sql` | 69 | Passed |
| `production_costing_behavior.sql` | 23 | Passed |
| `production_cost_authorization.sql` | 15 | Passed |
| `historical_cost_completeness.sql` | 32 | Passed |
| **Total** | **163** | **163 passed** |

The read-only `cloud_foundation_smoke.sql` check also completed successfully. The hosted test runs do not replace a future local disposable-database reset test or a separate concurrent-session/locking test.

### Remaining rollout item

Enable leaked-password protection in the Supabase Dashboard. Then synchronize the local repository with `git pull --ff-only origin main`, preserving the two pre-existing untracked app lockfiles and any other local-only files. Do not point local test commands at the hosted database.
