# Database migrations

Migrations live in `supabase/migrations` and must be applied in numeric/timestamp order:

1. `202612180001_platform_foundation.sql` — applications, farms, memberships, ponds, audit logs, RLS and tenant-owner invariants.
2. `202612180002_payment_and_provisioning.sql` — manual payment records and atomic verified-payment farm provisioning.
3. `202612180003_restrict_farm_owner_updates.sql` — limits farm-owner updates to profile columns; lifecycle and tenant identity remain platform-controlled.
4. `202612180004_add_foreign_key_indexes.sql` — indexes user-reference foreign keys to support cleanup and lookup performance.
5. `202612180005_lock_down_rls_auto_enable_rpc.sql` — assumes the externally provisioned `public.rls_auto_enable()` function exists, then revokes direct Data API execution from `PUBLIC`, `anon`, and `authenticated`. The hosted project owner supplied the enabled `ensure_rls` trigger definition and ACL; the function is not a Supabase built-in or created by this migration chain. For disposable local replay, install `supabase/bootstrap/rls_auto_enable.sql` before migrations and use the verifier in the same directory. Do not edit migration 005 to hide this precondition.
6. `202612190001_farm_operations.sql` — adds species, feed inventory, stocking, feeding, water-quality, mortality, harvest, population movements and adjustments, farm-configurable water thresholds, tenant RLS and atomic operational RPCs.

7. `202612200001_production_costing.sql` — adds stocking batches, feed purchase lots and the initial cost ledger.
8. `202612210001_automated_production_costing.sql` — reconstructs cohort counts, adds FIFO feed consumption and cost allocations, and connects mortality, harvest and direct batch expenses.
9. `202612220001_restrict_legacy_population_rpcs.sql` — removes authenticated access to the old mortality and harvest RPCs to prevent bypassing batch-costing operations.

10. `202612230001_production_reconciliation_reports.sql` — adds caller-context reconciliation views, transaction timestamps and bounded period reporting.
11. `202612240001_staff_water_dashboard.sql` — adds owner-controlled invitations and membership RPCs, explicit financial read permissions and safe operational projections, per-pond water-change schedules/history, dashboard aggregates, and auditable expense reversals.

12. `202612250001_financial_report_authorization.sql` — separates `financial_reports.read` from general operational reporting.
13. `202612260001_mark_unreconciled_historical_batches.sql` — marks batches with untrustworthy historical costing as incomplete.
14. `202612270001_correct_historical_cost_scoping.sql` — scopes unresolved historical costing to affected batches.
15. `202612280001_validate_explicit_event_allocations.sql` — validates event allocations against their source events.
16. `202612290001_consolidate_security_policies.sql` — consolidates farm RLS policies.
17. `202612300001_revoke_anonymous_farm_views.sql` — removes anonymous access to farm views.
18. `202612310001_consolidate_farm_policy_access.sql` — consolidates farm policy access rules.
19. `202612310002_index_uncovered_foreign_keys.sql` — indexes remaining uncovered foreign keys.
20. `202612310003_secure_farm_operational_views.sql` — secures operational views.
21. `202612310004_move_privileged_rpcs_private.sql` — moves privileged RPC implementations to the private schema.
22. `202612310005_revoke_trigger_function_execute.sql` — revokes direct trigger-function execution.
23. `202612310006_deny_client_access_application_intake.sql` — denies direct client access to application intake records.
24. `202612310007_verify_legacy_provision_rpc.sql` — verifies the reported legacy three-argument function's argument names and UUID result. Migration 001 replaces the implementation in place; migration 004 removes the transitional overload and installs the final token-bound overload atomically.
25. `202612310008_guard_staff_invitation_revoke.sql` — allows revocation only after an invitation is recorded as `SENT`; preserves `PENDING` claims while an Auth call could still be in flight.
26. `202701010001_atomic_onboarding_and_farm_admin.sql` — adds atomic application/payment administration, the original durable owner-approval claim, staff invitation checks and farm lifecycle controls.
27. `202701010002_cast_payment_review_decision.sql` — forward correction for validated enum assignment and cent-precision payment validation.
28. `202701010003_recoverable_owner_approval_claims.sql` — forward correction adding `INVITING` and `RELEASED` claim states, claim generations, private transition history, one-time invitation dispatch reservation, Auth user recording idempotency, explicit reasoned release, and safe completed replay. It preserves earlier migrations and does not delete farm applications, payment records, or Auth users.
29. `202701010004_guard_invitation_release_and_provision_tokens.sql` — prevents releasing a potentially in-flight Auth operation, requires the current claim token and authenticated platform-admin actor for provisioning, and records whether Auth dispatch returned.
30. `202701010005_harden_owner_approval_claim_recovery.sql` — blocks releasing all `INVITED` claims and reopening released claims whose history records an Auth user; validates current application status and verified payment before `CLAIMED → INVITING`.
31. `202701010006_fish_transfer_cohort_tracking.sql` — adds atomic cross-pond fish transfers, transfer-created production cohorts, source/origin lineage, transport-loss population and cost allocation, and tenant-scoped transfer history.
## Applied environment (recorded prior verification)

The prior repository audit records the dedicated AquaCulture project history through the first 23 migrations, ending at `202612310006_deny_client_access_application_intake.sql`. A read-only hosted investigation supplied for the current review reports the same history and a legacy three-argument `provision_approved_farm` RPC; it was not independently queried here. Migrations 24–30 are local forward migrations and have not been applied by this work.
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

The local chain contains 30 migrations. The 23-migration foundation ends at `202612310006_deny_client_access_application_intake.sql`; the seven forward changes 24–30 include the legacy RPC collision correction, the staff invitation revocation guard, and five onboarding migrations. They have not been applied to hosted Supabase. Database-side contract tests are present but have not been executed. See [the application workflow release plan](deployment/application-workflow-release-plan.md), `docs/production-costing.md`, and `docs/testing.md`.


202701020001_pond_batch_lifecycle.sql adds pond-scoped sequential batch numbers, an explicit zero-population close RPC, a farm-scoped pond lifecycle summary, and inventory-backed daily feeding. Run the full migration history and pgTAP suite in the CI disposable Supabase environment before applying it to a shared database. The local Docker engine is not required for ordinary API and web tests.


202701020002_audited_feeding_edits.sql adds atomic correction of FIFO daily feeding and an immutable before/after inventory and cohort allocation audit trail. It rejects edits that require replaying later accounting activity.
