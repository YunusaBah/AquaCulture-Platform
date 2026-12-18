# Database migrations

Migrations live in `supabase/migrations` and must be applied in numeric/timestamp order:

1. `202612180001_platform_foundation.sql` — applications, farms, memberships, ponds, audit logs, RLS and tenant-owner invariants.
2. `202612180002_payment_and_provisioning.sql` — manual payment records and atomic verified-payment farm provisioning.
3. `202612180003_restrict_farm_owner_updates.sql` — limits farm-owner updates to profile columns; lifecycle and tenant identity remain platform-controlled.

Before applying any migration:
1. Confirm the dashboard project is `YunusaBah_AquaCulture_Platform` (project ref `mmlvgqdfbvkwynyumxeo`).
2. Review SQL, constraints, grants and RLS policies.
3. Confirm a backup/restore path for any non-empty target database.
4. Apply using the Supabase CLI or SQL Editor only after explicit target confirmation.
5. Verify created tables, functions, policies, grants and indexes.

Never apply these migrations to SmartCampus or the legacy AquaCulture project. The dedicated AquaCulture project has not yet had these migrations applied.
