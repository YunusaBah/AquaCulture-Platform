# Architecture overview

The application has one business, one private farm workspace, and a public website.

## Access boundaries

- The public website renders without a Supabase session and contains Home, About Us, Products, Services, Gallery, and Contact.
- `/farm` is the private workspace. It signs in with email and password and verifies a session before loading farm data.
- The API validates tokens through Supabase Auth and ignores identity or role claims supplied in request bodies.
- The initial platform administrator must match both the configured email and trusted administrator metadata.
- Staff must be authorized by the administrator and have an active farm membership. Backend checks and RLS remain the security boundary.
- Service-role/secret credentials are only used by the API.

## Farm data

The existing PostgreSQL farm schema, operational tables, RPCs, RLS, and audit records remain in place. Existing farm modules use these tables and RPCs; planned Pumps & Equipment, Budgets, Sales, and Website Management entries remain placeholders in this foundation task.

The historical migration directory contains older onboarding and marketplace schema migrations. They are not mounted in the current API or web app. `202701070001_retire_platform_marketplace_access.sql` revokes client grants and policies without dropping database objects or deleting records. The migration is not applied. The hosted migration ledger was not inspected, so reconcile the ledger and catalog using a read-only preflight before any migration release.
