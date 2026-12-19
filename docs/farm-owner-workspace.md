# Farm owner workspace

The authenticated farm portal is served at `/farm`. It uses the Supabase browser client only with the publishable key and sends the user's access token to the Express API. The API validates the token, resolves the user's active farm membership, and scopes all farm and pond queries to that membership's `farm_id`.

## Current scope

- Supabase password sign-in and persistent session handling.
- Active farm membership and tenant status check.
- Farm overview and current membership role.
- Farm profile updates by the OWNER role only.
- Pond listing for active farm members.
- Pond create/update by the OWNER role only in this milestone.
- Duplicate pond-name conflict handling within one farm.
- Server-side audit record for pond creation.
- Operational dashboard, species catalog, stocking, feeding/inventory, water quality, mortality, harvest, population and farm reports are available under the workspace.

The first approved owner is invited during the platform application approval workflow. There is no public farm registration or role self-assignment from the farm portal.

See [Farm operations](farm-operations.md) for the operational schema, endpoint reference, permission keys, calculation rules and manual workflow.

## API routes

All routes require a valid Supabase bearer token:

- `GET /api/v1/farm/workspace`
- `PATCH /api/v1/farm/profile`
- `GET /api/v1/farm/ponds`
- `POST /api/v1/farm/ponds`
- `PATCH /api/v1/farm/ponds/:pondId`

Operational endpoint paths and request behavior are documented in `farm-operations.md`.

The API resolves membership from `farm_memberships.user_id = auth.uid()`, requires an active membership and active farm, and uses the authenticated user's Supabase client for farm data so PostgreSQL RLS remains in force. The service-role client is used only server-side for the audit insert after the tenant and owner checks have passed.

## Local setup and testing

Configure `apps/web/.env` with the Supabase URL, publishable key and API URL. Do not place the Supabase secret/service-role key in the web environment.

Open `http://localhost:5173/farm`. A valid invited owner/member account is required. If the user is authenticated but has no active farm membership, the portal displays a clear access message rather than showing another tenant's data.

Run API tests, web lint and web build before manual testing. Use a dedicated test farm and test account; verify a member of farm A cannot read or modify farm B's ponds.
