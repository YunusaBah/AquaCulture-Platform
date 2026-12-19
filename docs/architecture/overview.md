# Architecture overview

AquaCulture is one shared application serving independent farm tenants.

- React is a public client. It may use a Supabase publishable key, never a secret/service-role key.
- Express owns public application intake and future privileged workflows. Server-only credentials stay in `apps/api/.env`.
- Supabase Auth owns identity. The API verifies bearer tokens with `auth.getUser`; it does not trust client-supplied IDs or roles.
- PostgreSQL is the source of truth. Tenant-owned records carry `farm_id`; RLS protects exposed tables.
- Platform administrator authorization is a server-managed `app_metadata.platform_role` claim. Never use user-editable metadata for authorization.
- Each Auth user can belong to one farm; a farm can have at most one owner.

This is a foundation, not the complete operational schema. Each operational module must add tenant-scoped tables, constraints, indexes, RLS and tests together.
