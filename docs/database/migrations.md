# Database migrations

`supabase/migrations` contains the versioned schema history for this repository. The older files include platform onboarding and marketplace schema because later SQL depends on or supersedes those objects. Their presence does not mean those features are mounted in the Aqua Gambia application.

Migrations are ordered by their timestamp filename. The recent authorization sequence is:

- `202701050001_platform_admin_staff_management.sql` ? establishes administrator and staff management functions and policies.
- `202701060001_single_admin_authorized_accounts.sql` ? binds the platform administrator to the configured identity, requires authorized active staff membership, and revokes legacy owner-driven staff functions.
- `202701070001_retire_platform_marketplace_access.sql` ? forward migration that revokes client access and legacy marketplace function execution, restricts new cash links, and provides an administrator-only single-farm initializer. It retains historical tables, rows, Storage objects and Auth users.

The local migration chain and SQL were reviewed, including references used by the new migration. A hosted migration ledger and catalog were not queried during this work. The hosted project?s migration state therefore remains unverified; do not infer pending migrations from these files or replay the directory after the application-data clear. Compare the hosted ledger and schema catalog read-only before planning a migration release. No migration from this cleanup was applied to hosted Supabase.

## Safety and local verification

- Keep existing farm tables, data, Auth users, memberships and administrator accounts intact.
- Do not reset the live database or apply SQL to hosted Supabase from this repository task.
- Use a disposable local Supabase database to execute SQL/pgTAP migration tests. The Supabase CLI, PostgreSQL client and Docker were unavailable in the current environment, so those tests could not be executed here.
- The API test suite includes static checks for migration ordering, required referenced objects, administrator identity checks, and the additive/no-delete shape of migration `202701070001`.
- The checked-in `supabase/config.toml` has `enable_signup = false` for local Auth. Verify the hosted Auth signup setting separately; local configuration does not prove hosted configuration.

Before any future hosted migration, verify the target project and migration history, inspect dependencies and RLS/grants in its catalog, confirm a backup and recovery path, then use the normal Supabase migration workflow after a separately approved release plan.
