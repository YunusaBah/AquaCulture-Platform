# Permissions

Farm authorization is enforced in the Express API and independently by database row-level security policies and security-definer RPCs. The active farm is resolved from the authenticated user's membership. A platform administrator claim alone does not grant farm access.

- **Owner:** receives full access within their own active farm.
- **Manager and worker:** need the relevant boolean permission in the membership's `permissions` JSON. UI controls are hidden where practical, but the API and database remain the enforcement points.
- **Platform administrator:** can use platform review workflows, but must also have a farm membership to access farm operations.

The owner can invite only managers and workers, revoke pending invitations, deactivate/reactivate staff, edit delegated permissions and review staff audit events. Managers and workers cannot modify memberships or invite staff. A manager cannot grant themselves permissions, create an owner or transfer ownership. The database removes direct authenticated membership writes and checks owner membership inside each staff-management RPC.

Delegated permission keys include `ponds.manage`, `species.read`, `species.write`, `stocking.read`, `stocking.write`, `feeding.read`, `feeding.write`, `inventory.write`, `water_quality.read`, `water_quality.write`, `water_quality.manage`, `mortality.read`, `mortality.write`, `harvest.read`, `harvest.write`, `population.read`, `population.manage`, `production_cost.write`, `reports.read`, and `financial_reports.read`. Only the owner can manage staff; `financial_reports.read` is not inherited from `reports.read`. Cost-bearing database tables and RPCs require the explicit financial permission.

Supabase Auth invitations run through the Express server with its server-only secret key. Configure `SUPABASE_SECRET_KEY` (or the existing server-side service-role alias) and set the Supabase Auth site/redirect URL; `SUPABASE_INVITE_REDIRECT_URL` can override the redirect. The invited user must accept the email before the database RPC activates their farm membership. If email delivery or project redirect configuration is unavailable, invitation creation returns an error and the pending database record is cancelled.

See [the role model](permissions/role-model.md) and [farm operations](farm-operations.md).
