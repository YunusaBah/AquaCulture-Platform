# Architecture

AquaCulture is a tenant-scoped farm management application for independent farms.

- The React and Vite client renders the public application and authenticated farm workspace. It uses the signed-in Supabase access token for farm API requests.
- The Express API validates bearer tokens, resolves the caller's active farm membership and checks delegated permissions before data access. Request bodies do not supply a trusted farm ID.
- Supabase Auth provides identity. PostgreSQL is the source of truth for farm, operational, inventory and production-costing records.
- Tenant-owned tables carry `farm_id`, use row-level security and have farm-scoped foreign keys or policies. Costing and population transactions are implemented as database RPCs that independently derive the farm from `auth.uid()` and check permission.
- Migrations are versioned in `supabase/migrations`. The costing and reconciliation migrations in this branch are local changes and have not been applied to a connected project.

The current application includes onboarding and platform review, farm profiles and ponds, species, stocking, feeding, water readings, per-pond water-change schedules, mortality, harvest, population adjustments, owner-managed staff invitations and batch production costing. The farm dashboard returns bounded SQL aggregates for operational charts and hides financial values unless the caller has explicit financial-report permission. It does not yet include a complete accounting or sales ledger, marketplace ordering or production deployment.

See [farm operations](farm-operations.md), [production costing](production-costing.md), [permissions](permissions.md), and [database migrations](database-migrations.md) for behavior and constraints.
