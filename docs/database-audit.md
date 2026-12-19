# Database migration and costing audit

Audit date: 2026-12-19. Scope: the 11 original migrations present at review start, plus the three corrective migrations now in the local chain. Review was static against repository SQL. The hosted Supabase database was not contacted or changed, and no migration was applied.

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

## Security and migration review

- All 15 migrations in the reviewed chain contain one explicit `BEGIN` and `COMMIT`. No `CREATE INDEX CONCURRENTLY` or other obvious transaction-prohibited command was found.
- New `SECURITY DEFINER` routines reviewed use `SET search_path=''` and schema-qualified relations. Trigger functions inaccessible to API roles have explicit execution revokes. Public RPCs generally revoke `PUBLIC` and `anon`, then grant only the required role. The period report exception was the authorization predicate, now corrected; the receipt overload ACL is also corrected.
- Cost-bearing base tables have RLS enabled, authenticated direct write privileges are revoked, and later policies use `financial_reports.read`. Cost reconciliation views use `security_invoker=true`; sensitive source projections use permission predicates and base-table direct-select revokes.
- Every farm-owned base table declared in this migration chain is RLS-enabled. Farm-scoped policies resolve membership or an explicit permission; operational tables use a migration loop for RLS and policy creation. Tables without client access (applications, payments, ledger write surfaces) revoke direct client privileges. Views either use invoker RLS or explicit farm permission predicates.
- `get_farm_dashboard` intentionally permits general reports access to operational aggregates while returning financial JSON fields only to owners or callers with `financial_reports.read`. It was reviewed as a separate path and was not changed.
- The reviewed tenant-sensitive RPCs derive the farm from `auth.uid()` and validate pond/batch/farm membership. The cost period RPC also scopes rows by the derived farm and ties batches to the ledger farm.
- API farm routes derive `farm_id` from the authenticated user's active membership. Queries with pond, batch, expense, species, or invitation identifiers also constrain by that farm or call RPCs that repeat the tenant and permission checks. Static route review found no verified cross-farm direct-object-reference bypass.
- Platform-admin API middleware checks the signed `app_metadata.platform_role`; the database uses the same trusted JWT claim. No privilege decision reads user-editable `user_metadata`.
- The migrations are ordered by filename dependencies: platform foundation, payment/provisioning, owner update restrictions, foundation FK indexes, RLS event RPC restriction, farm operations, base costing, automated costing, legacy RPC restrictions, reconciliation/reporting, staff/dashboard, financial authorization correction, historical completeness correction, historical cohort-scoping correction, then explicit event allocation validation.
- The authorization correction uses `CREATE OR REPLACE FUNCTION`, reapplies execute grants, and leaves the already-reviewed original migration unchanged. The completeness corrections recompute only `cost_complete`, narrow manual-feed trigger/RPC scope, and limit new costed allocations to batches stocked by event time; they do not delete source rows or change existing recorded amounts. The internal completeness classifier has a fixed empty search path and no execute grants to API roles.
- `202612280001_validate_explicit_event_allocations.sql` replaces only the private completeness classifier and recomputes only `cost_complete`. For explicitly batched mortality and harvest, all allocation quantities must sum exactly to the source event quantity and every allocation must name the event's batch. Missing, short, excessive, null-cost, pre-stocking, or misassigned allocations leave the named cohort incomplete. Misassigned allocation recipients are not marked incomplete solely because an explicit source event names another cohort. Unallocated event behavior remains conservative. The replacement function retains `SECURITY DEFINER`, a fixed empty `search_path`, schema-qualified references, and revoked execution for `PUBLIC`, `anon`, `authenticated`, and `service_role`.
- Static inspection cannot prove all RLS behavior, all transitive grants, or migration success against a specific deployed catalog. `202612180005` assumes the Supabase project event-trigger function `public.rls_auto_enable()` exists; this dependency is platform-provided rather than created by the chain.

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

The new assertions are executable pgTAP SQL but were not executed here. PostgreSQL, `psql`, `pg_isready`, and the Supabase CLI are unavailable; Docker is installed but its engine is stopped. No PostgreSQL behavior is claimed as verified.

`supabase/tests/production_costing_behavior.sql` contains 23 transactional behavior assertions with isolated fixtures. It exercises normalized FIFO across two lots, exact total and multi-cohort cost allocation, future-cohort exclusion for costed/manual feed, mortality, and harvest, explicit-batch feeding, partial mortality/harvest costing, direct expense posting and idempotent reversal, uncosted manual feeding, explicit manual-feed cohort scoping, and population reconciliation.

`supabase/tests/historical_cost_completeness.sql` contains 32 isolated classifier assertions for explicit/unallocated events, multiple cohorts, event dates before/after stocking, different species, closed batches, allocation coverage, and preservation of financial amounts. Added cases cover complete, missing, partial, excessive, and wrong-batch explicit mortality and harvest allocations; paired controls verify unrelated cohorts remain complete, and repeated classifier runs verify stable results. It simulates the correction's classifier/recomputation over test fixture rows. All three new suites remain unexecuted. They do not simulate simultaneous sessions; pond/lot locking and rollback under contention still require a separate two-session test. The historical backfill correction should also be run on a sanitized copy of representative pre-costing records before any populated-database rollout.

```powershell
supabase start
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 -c "CREATE OR REPLACE FUNCTION public.rls_auto_enable() RETURNS event_trigger LANGUAGE plpgsql AS 'BEGIN RETURN; END;';"
supabase migration up
supabase test db
```

Prerequisites are the Supabase CLI, the already-approved local Docker-compatible engine, and the repository's configured PostgreSQL 17 local stack. The chain assumes `public.rls_auto_enable()` exists for migration 5, but does not define that platform event-trigger function. The command above creates a no-op compatibility stub only in the loopback local database so the revoke migration can run; it does not create an event trigger. Recreate the stub after any local database reset and before `supabase migration up`. Keep the CLI unlinked and confirm it reports the local target before applying migrations or running tests. Never substitute a hosted database URI. No new tooling or services were installed for this review.

Do not use the hosted project for these fixture tests.

## Validation performed

- `npm test`: passed, 19 API tests.
- `npm run lint`: passed.
- `npm run build`: passed (Vite production build).
- `npm --prefix apps/api audit --audit-level=high`: passed, 0 vulnerabilities reported.
- `npm --prefix apps/web audit --audit-level=high`: passed, 0 vulnerabilities reported.
- Frontend test suite: none is configured in the repository; lint and production build were run.
- PostgreSQL/pgTAP: not run. `supabase` and `psql` are unavailable, and Docker's Linux engine is not running. The SQL suites remain executable cases, not verified behavior.
- Hosted Supabase: not contacted. No migrations were applied.
- API tenant authorization: static review found route queries derive an active membership farm and filter reads/writes by that farm; write RPCs independently resolve membership and validate pond/batch ownership. No verified cross-tenant API bypass was found in reviewed routes.
- Platform administrator checks use the signed `app_metadata.platform_role` claim in both API and database. No `user_metadata`-based platform privilege path was found.
- Rollout readiness: not ready for controlled production rollout until the new pgTAP suites and corrected historical classification have been exercised against a disposable PostgreSQL copy and the unindexed foreign-key review items are resolved or accepted.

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

For an existing database that already has the original 11 migrations, review and apply the four corrective migrations in order. This document does not authorize applying SQL to the hosted database.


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
| `farm_operations.sql` | 23 | Passed |
| `production_costing.sql` | 69 | Passed |
| `production_costing_behavior.sql` | 23 | Passed |
| `production_cost_authorization.sql` | 15 | Passed |
| `historical_cost_completeness.sql` | 32 | Passed |
| **Total** | **162** | **162 passed** |

The read-only `cloud_foundation_smoke.sql` check also completed successfully. The hosted test runs do not replace a future local disposable-database reset test or a separate concurrent-session/locking test.

### Remaining rollout item

Enable leaked-password protection in the Supabase Dashboard. Then synchronize the local repository with `git pull --ff-only origin main`, preserving the two pre-existing untracked app lockfiles and any other local-only files. Do not point local test commands at the hosted database.
