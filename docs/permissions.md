# Permissions

Farm authorization is enforced in the Express API and independently by database row-level security policies and security-definer RPCs. The active farm is resolved from the authenticated user's membership. A platform administrator claim alone does not grant farm access.

- **Owner:** receives full access within their own active farm.
- **Manager and worker:** need the relevant boolean permission in the membership's `permissions` JSON. UI controls are hidden where practical, but the API and database remain the enforcement points.
- **Platform administrator:** can use platform review workflows, but must also have a farm membership to access farm operations.

Operational permission keys include `species.read`, `species.write`, `stocking.read`, `stocking.write`, `feeding.read`, `feeding.write`, `inventory.write`, `water_quality.read`, `water_quality.write`, `water_quality.manage`, `mortality.read`, `mortality.write`, `harvest.read`, `harvest.write`, `population.read`, `population.manage`, and `reports.read`. Production expense writes require `production_cost.write`.

The current release does not implement staff invitation or membership-permission editing endpoints. Do not claim delegated staff management is complete. See [the role model](permissions/role-model.md) and [farm operations](farm-operations.md).
