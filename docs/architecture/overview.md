# Architecture overview

AquaCulture is one shared application serving independent farm tenants.

- React is a public client. It may use a Supabase publishable key, never a secret/service-role key.
- Express owns public application intake and future privileged workflows. Server-only credentials stay in `apps/api/.env`.
- Supabase Auth owns identity. The API verifies bearer tokens with `auth.getUser`; it does not trust client-supplied IDs or roles.
- PostgreSQL is the source of truth. Tenant-owned records carry `farm_id`; RLS protects exposed tables.
- Platform administrator authorization is a server-managed `app_metadata.platform_role` claim. Never use user-editable metadata for authorization.
- Each Auth user can belong to one farm; a farm can have at most one owner.

## Browser to API requests

The browser uses `apps/web/src/lib/api.js` for API traffic. Configure `VITE_API_BASE_URL` to the deployed API origin; only development builds fall back to `http://localhost:5000`. The client obtains the current Supabase session token for each protected request, so a refreshed token is used without keeping a stale copy in page state. Public application intake explicitly opts out of bearer authentication. The client supports JSON and blob responses, abort signals and safe error parsing; it never retries writes. A protected 401 clears the local Supabase session.

The admin application pages call `/api/v1/admin/*`. The farm workspace calls `/api/v1/farm/*`, including invitation acceptance. Operational views and writes call `/api/v1/farm/operations/*`; the production expense CSV uses that same route and requires financial report authorization. The API checks active farm membership and permissions and scopes operational reads and writes to the membership's farm. Suspended farms receive an explicit `FARM_INACTIVE` response.

On an auth user change, admin and farm workspaces remount under that user's key so prior user-specific component state is discarded. Sign-out requests local Supabase sign-out. Server-side authorization remains authoritative; hiding a form based on permissions is only a usability measure.

This is a foundation, not the complete operational schema. Each operational module must add tenant-scoped tables, constraints, indexes, RLS and tests together.
