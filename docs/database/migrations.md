# Database migrations

Migrations live in `supabase/migrations` and must be applied in numeric/timestamp order:

1. `202612180001_platform_foundation.sql` — applications, farms, memberships, ponds, audit logs, RLS and tenant-owner invariants.
2. `202612180002_payment_and_provisioning.sql` — manual payment records and atomic verified-payment farm provisioning.
3. `202612180003_restrict_farm_owner_updates.sql` — limits farm-owner updates to profile columns; lifecycle and tenant identity remain platform-controlled.
4. `202612180004_add_foreign_key_indexes.sql` — indexes user-reference foreign keys to support cleanup and lookup performance.
5. `202612180005_lock_down_rls_auto_enable_rpc.sql` — preserves the Supabase-owned `ensure_rls` event trigger while revoking direct Data API execution of its SECURITY DEFINER function from public and authenticated application roles.
6. `202612190001_farm_operations.sql` — adds species, feed inventory, stocking, feeding, water-quality, mortality, harvest, population movements and adjustments, farm-configurable water thresholds, tenant RLS and atomic operational RPCs.

7. `202612200001_production_costing.sql` — adds stocking batches, feed purchase lots and the initial cost ledger.
8. `202612210001_automated_production_costing.sql` — reconstructs cohort counts, adds FIFO feed consumption and cost allocations, and connects mortality, harvest and direct batch expenses.
9. `202612220001_restrict_legacy_population_rpcs.sql` — removes authenticated access to the old mortality and harvest RPCs to prevent bypassing batch-costing operations.

10. `202612230001_production_reconciliation_reports.sql` — adds caller-context reconciliation views, transaction timestamps and bounded period reporting.
11. `202612240001_staff_water_dashboard.sql` — adds owner-controlled invitations and membership RPCs, explicit financial read permissions and safe operational projections, per-pond water-change schedules/history, dashboard aggregates, and auditable expense reversals.

## Applied environment

These five migrations have been applied and verified on the dedicated project:

- Project: `YunusaBah_AquaCulture_Platform`
- Project ref: `mmlvgqdfbvkwynyumxeo`
- Region: `eu-west-2`

The migration history contains all five entries. The six foundation tables exist in `public`, and RLS is enabled on each. No farm or application test data has been inserted.

## Change procedure

Before applying any future migration:
1. Confirm the target project is `YunusaBah_AquaCulture_Platform` (project ref `mmlvgqdfbvkwynyumxeo`).
2. Review SQL, constraints, grants and RLS policies.
3. Confirm a backup/restore path for any non-empty target database.
4. Apply using the Supabase migration workflow only after explicit target confirmation.
5. Verify migration history, tables, functions, policies, grants and indexes.

Never apply these migrations to SmartCampus or the legacy AquaCulture project. Keep all secret/service-role credentials out of Git and browser bundles.

### Farm operations migration handling

The operations migration is new and sequential; the five existing foundation migrations remain unchanged. Validate it against a disposable local Supabase database before any shared environment. It creates security-definer functions with an empty `search_path`, fully qualified objects, authenticated-only execute grants, and row locks for fish population and feed inventory transactions. The API uses the signed-in user's Supabase client so tenant RLS is exercised; it does not take `farm_id` from request data.

Migrations 006–011 have not been applied to any connected Supabase project. This environment has neither the Supabase CLI nor `psql`; Docker is installed but its daemon is not running. Database-side contract tests are committed but have not been executed. See `docs/production-costing.md` and `docs/testing.md`.
