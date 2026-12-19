# Initial schema

The first migration creates:

- `farm_applications`: public onboarding submissions; only the server-side service role can access it.
- `farms`: approved farm tenants.
- `farm_memberships`: one Auth user belongs to one farm, with OWNER/MANAGER/WORKER roles.
- `ponds`: first tenant-scoped operational resource.
- `audit_logs`: append-oriented audit record storage.

Tenant access helpers check both active membership and ACTIVE farm status. Private membership lookup functions use a fixed empty search path to avoid recursive RLS. A deferred constraint trigger requires every committed farm to have exactly one OWNER membership; farm creation and initial owner membership must therefore happen in one transaction.

The migration intentionally does not yet implement farm approval/provisioning endpoints, delegated manager permissions, or pond CRUD routes. Those belong in the next backend milestone.
