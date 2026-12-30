# Aqua Gambia

Aqua Gambia is a single-farm fish farming business website and private farm management workspace.

## Project structure

- `apps/web`: React + Vite public website and authenticated farm workspace.
- `apps/api`: Express API, Supabase token verification, and server-side farm authorization.
- `supabase/migrations`: versioned PostgreSQL schema, operational workflows, and RLS policies.
- `docs`: farm operations, permissions, database, and local verification notes.

## Local setup

Use Node.js 22.18+ and npm 10+.

```powershell
npm install --prefix apps/api
npm install --prefix apps/web
Copy-Item apps/api/.env.example apps/api/.env
npm run dev:api
# In another terminal:
npm run dev:web
```

Configure `apps/api/.env` with the Supabase URL, publishable key, server-only secret, and configured administrator email. Configure `apps/web/.env` from `apps/web/.env.example` with the Supabase URL, publishable key, and API base URL. Never put a Supabase secret/service-role key in browser code or commit an environment file.

The public website is available at `http://localhost:5173`. The private farm workspace is at `http://localhost:5173/farm` and requires a valid administrator or administrator-authorized active staff session. Public account registration is disabled.

The API health check is `http://localhost:5000/api/v1/health/live`.

## Farm workspace

The workspace navigation covers Home / Overview, Ponds, Pumps & Equipment, Inventory, Fish Transfers, Feeding, Mortality, Water Quality, Cash & Finance, Sales, Harvest, Budgets, Reports, Staff & Access, and Website Management. Some planned sections remain placeholders; this foundation cleanup does not add their module functionality.

Population summaries are part of Home / Overview. Staff access is managed by the configured Aqua Gambia administrator.

## Database safety

Migrations are versioned. The repository does not contain a verified copy of the hosted Supabase migration ledger, and this project must not blindly replay migrations. Review the target project's migration history and catalog before applying any pending migration. The marketplace-retirement migration revokes client access without dropping tables or deleting rows; it has not been applied.

See [farm operations](docs/farm-operations.md), [production costing](docs/production-costing.md), [permissions](docs/permissions.md), [database migrations](docs/database-migrations.md), and [testing](docs/testing.md).
