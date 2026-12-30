# Aqua Gambia administrator access

The configured administrator signs in through the private farm workspace at `/farm`. The backend accepts administrator access only when the verified Supabase Auth email matches `AQUAGAMBIA_ADMIN_EMAIL` and trusted `app_metadata.platform_role` is `PLATFORM_ADMIN`.

The administrator's workspace includes Staff & Access. Staff invitations, active status, role, module permissions, and password reset requests are handled through authenticated `/api/v1/admin/staff/*` endpoints. Those endpoints require the administrator middleware and operate only against the single active Aqua Gambia farm. The database staff RPCs independently check trusted administrator identity.

Public registration is disabled. Never set administrator roles through user-editable metadata, client input, or public routes. Never expose Supabase secret/service-role credentials to the browser.

## Database release status

`202701050001_platform_admin_staff_management.sql` and `202701060001_single_admin_authorized_accounts.sql` are local migrations. `202701070001_retire_platform_marketplace_access.sql` adds revocation of client marketplace/customer access without dropping data or objects. No migration was applied as part of this cleanup.

The hosted migration ledger and catalog were not accessed. Before applying pending migrations, compare `supabase_migrations.schema_migrations` and the actual function, table, policy, and grant definitions read-only. Do not reapply migrations just because a local file exists.
