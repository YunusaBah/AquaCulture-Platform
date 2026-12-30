# Aqua Gambia farm workspace

The private workspace is served at `/farm`. The browser uses the Supabase publishable key for email-and-password sign-in and sends the access token to the Express API. The API validates the token with Supabase Auth, admits the configured `PLATFORM_ADMIN` identity or administrator-authorized active staff, and farm data access remains subject to PostgreSQL RLS.

## Current scope

- Password sign-in and persistent Supabase sessions; no public registration link.
- A single Aqua Gambia farm workspace initialized by the configured platform administrator.
- Overview with farm population and production summaries.
- Ponds, equipment, inventory, transfers, feeding, mortality, water quality, cash and finance, sales, harvest, budgets and reports.
- Staff & Access and Website Management for the administrator.
- Staff permissions checked in the API and by database functions/RLS.

The initial administrator account is preserved. The administrator creates or authorizes staff; old owner-driven onboarding and account-management routes are not mounted. No customer registration or marketplace workflow belongs to this application.

See [Farm operations](farm-operations.md) for operational records, API behavior and permission keys.

## API and database boundaries

Every private API route uses authentication middleware. Farm routes use the authenticated user's Supabase client so RLS is exercised; administrator-only staff management uses the service-role client only on the server after the platform-admin check. Staff membership must be active and linked to an active farm. Clients cannot select a farm ID or elevate their own role and permissions.

## Local setup and testing

Configure local API and web environment files with the Supabase URL and publishable key. Keep the Supabase secret/service-role key server-side and out of Git. The checked-in local Supabase configuration disables signup; verify the hosted Auth setting separately before any release.

Open `http://localhost:5173/farm`. A valid administrator or invited staff account is required. The one-time workspace initializer is administrator-only and refuses to create a second farm. The application code and migrations do not delete or recreate Auth users.
