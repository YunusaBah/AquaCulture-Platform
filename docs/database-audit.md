# Database migration and costing audit

Audit date: 2026-12-19. Scope: the 11 original migrations present at review start, plus the corrective migrations added by this audit. Review was static against repository SQL. The hosted Supabase database was not contacted or changed, and no migration was applied.

## Findings and changes

| Severity | Finding | Status |
| --- | --- | --- |
| High | `get_production_cost_period` in `202612230001_production_reconciliation_reports.sql` authorized with `reports.read`, exposing financial ledger aggregates to staff without finance permission. | Fixed in `202612250001_financial_report_authorization.sql`; original migration preserved. Regression cases added in `supabase/tests/production_cost_authorization.sql`. |
| High | The historical batch backfill can leave `cost_complete=true` when legacy feeding or population events were never allocated to that batch's cost ledger. | Fixed conservatively in `202612260001_mark_unreconciled_historical_batches.sql`: affected batches are marked incomplete; source events and recorded amounts are preserved. |
| Medium | Finance rows can be read directly through the caller-scoped cost reconciliation and batch cost views if the caller has finance table access. The newer financial RLS policies and explicit financial capability checks are consistent with that design. | No additional exposure found in the reviewed definitions; verify grants/RLS against the target Postgres version before production use. |
| Medium | Child-side foreign-key indexes are incomplete for several high-volume relationships, including costing allocation/event references and water-change schedule references. Some parent keys have indexes, but indexes whose leading columns differ do not cover all FK checks. | Not changed in this authorization-focused patch. Add reviewed indexes in a separate migration after workload and lock impact review. |
| Medium | Backdated feeding/mortality/harvest operations are applied against current lot/batch state. The schema preserves the supplied event timestamp, but the routines do not replay later events or restate subsequent cost allocations. A late record can therefore leave historical FIFO and cohort cost chronology inconsistent even when the current balance is nonnegative. | Remaining integrity risk. Require chronological operational entry or design an auditable replay/restatement process before relying on retrospective records. |
| Medium | Proportional multi-batch feed and per-fish mortality/harvest cost use cent rounding with a final-feed-allocation remainder adjustment; mortality/harvest round each batch's proportional share independently. Reconciliation views expose variances, but do not enforce zero-variance ledger invariants. | Requires behavioral tests for multi-cohort and repeated partial mortality/harvest, especially penny-level drift. |
| Medium | Legacy population RPCs and pooled feed inventory RPCs are revoked by later migrations, while the new batch costing RPCs write source events, allocations, and ledger rows transactionally. Direct writes to costing ledgers are revoked from API roles. | Static privilege review only; rollback and concurrent execution remain unverified without PostgreSQL. |
| Low | Historical batch backfill creates one batch per stocking event and applies recorded population movement deltas to its live count. Unassignable legacy operational activity has no fully evidenced cohort cost history. | The new correction marks batches affected by unallocated historical feed, mortality, harvest, or population adjustments incomplete. Verify historical data shape before applying to any real dataset. |

## Security and migration review

- All 13 migrations in the reviewed chain contain one explicit `BEGIN` and `COMMIT`. No `CREATE INDEX CONCURRENTLY` or other obvious transaction-prohibited command was found.
- New `SECURITY DEFINER` routines reviewed use `SET search_path=''` and schema-qualified relations. Trigger functions inaccessible to API roles have explicit execution revokes. Public RPCs generally revoke `PUBLIC` and `anon`, then grant only the required role. The period report exception was the authorization predicate, now corrected.
- Cost-bearing base tables have RLS enabled, authenticated direct write privileges are revoked, and later policies use `financial_reports.read`. Cost reconciliation views use `security_invoker=true`; sensitive source projections use permission predicates and base-table direct-select revokes.
- `get_farm_dashboard` intentionally permits general reports access to operational aggregates while returning financial JSON fields only to owners or callers with `financial_reports.read`. It was reviewed as a separate path and was not changed.
- The reviewed tenant-sensitive RPCs derive the farm from `auth.uid()` and validate pond/batch/farm membership. The cost period RPC also scopes rows by the derived farm and ties batches to the ledger farm.
- The migrations are ordered by filename dependencies: platform foundation, payment/provisioning, owner update restrictions, foundation FK indexes, RLS event RPC restriction, farm operations, base costing, automated costing, legacy RPC restrictions, reconciliation/reporting, staff/dashboard, financial authorization correction, then historical completeness correction.
- The authorization correction uses `CREATE OR REPLACE FUNCTION`, reapplies execute grants, and leaves the already-reviewed original migration unchanged. The historical-cost correction updates only `cost_complete=false`; neither migration deletes source rows or changes recorded amounts.
- Static inspection cannot prove all RLS behavior, all transitive grants, or migration success against a specific deployed catalog. `202612180005` assumes the Supabase project event-trigger function `public.rls_auto_enable()` exists; this dependency is platform-provided rather than created by the chain.

## Costing logic review

- Feed receipts normalize `g` and `lb` to `kg` and keep `litre` separate. FIFO selection filters by farm, feed identity/formulation/pellet size, normalized unit, available quantity, and purchase time, then locks eligible lots in deterministic purchase-time/id order.
- Feed consumption and cost allocation run in one transaction. Insufficient compatible inventory raises an exception, rolling back event, lot consumption, and ledger writes. Multiple live batches receive population-weighted quantities/costs; the final batch receives quantity and cost rounding remainder. Explicit-batch feeding targets only that live batch.
- Pond row locking serializes operations for a pond. Lot row locks serialize shared inventory consumption across ponds. No local Postgres load/concurrency test was available to verify deadlock or contention behavior.
- Costed mortality and harvest allocate oldest live cohorts unless an explicit batch is supplied, reduce live quantity and remaining cost, and record event allocations. Uncosted batches keep null event costs and do not fabricate ledger values. Legacy manual feed marks active batches incomplete.
- Direct production expenses target one open batch and atomically add an expense, ledger row, and remaining batch cost. Reversals are append-only, idempotent by farm/key, reject transferred/closed costs, and create a negative adjustment plus correction record.
- Feed purchases are recorded as inventory lots; only consumed feed is added to production batch cost. Purchase value remains inventory value until consumption, avoiding purchase-plus-consumption double counting in batch costs. The dashboard reports purchases and consumption separately.
- Reconciliation views report feed quantity/value discrepancy and batch expected remaining cost variance. They are diagnostic only; no constraint or deferred trigger rejects inconsistent totals.
- Retrospective records do not replay the ledger, FIFO lot history, or downstream cohort balances. Multi-cohort weighted rounding and multiple partial mortality/harvest operations need SQL regression cases before claiming cent-exact conservation.

## Database regression suite

`supabase/tests/production_costing.sql` contains 55 existing costing, permissions, views, and schema assertions. `supabase/tests/production_cost_authorization.sql` adds five assertions using isolated fixture users and farms inside a rolled-back transaction:

1. `reports.read` alone is rejected by the cost period RPC.
2. A farm owner can read their farm's financial report.
3. A different farm owner has no financial permission on the first farm.
4. The RPC returns only the caller's farm's financial amount.
5. `anon` has no execute privilege on the protected RPC.

The five new assertions are executable pgTAP SQL but were not executed here. The `supabase` CLI and `psql` are unavailable, and Docker is installed without a running engine. No PostgreSQL behavior is claimed as verified. Run the suites against a disposable local Supabase database with the full migration chain:

`supabase/tests/production_costing_behavior.sql` adds 16 transactional behavior assertions with isolated fixtures. It exercises normalized FIFO across two lots, exact total and multi-cohort cost allocation, explicit-batch feeding, partial mortality/harvest costing, direct expense posting and idempotent reversal, uncosted manual feeding, and population reconciliation. These cases are also unexecuted. They do not simulate simultaneous sessions; pond/lot locking and rollback under contention still require a separate two-session test. The historical backfill correction itself should be validated with a copy of representative pre-costing rows before applying to any populated database.

```powershell
supabase start
supabase db reset
supabase test db
```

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

For an existing database that already has the original 11 migrations, review and apply the two corrective migrations in order. This document does not authorize applying SQL to the hosted database.
