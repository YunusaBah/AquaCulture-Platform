# AquaCulture Platform

A multi-tenant aquaculture farm management platform and fish harvest marketplace.

## Structure
- `apps/web`: React + Vite public website and future authenticated workspaces.
- `apps/api`: Express API and server-side Supabase integration.
- `supabase/migrations`: version-controlled PostgreSQL schema and RLS.
- `docs`: architecture, permissions and workflows.

## Requirements
Node.js 22.18+ and npm 10+.

## Local setup
```powershell
npm install --prefix apps/api
npm install --prefix apps/web
Copy-Item apps/api/.env.example apps/api/.env
npm run dev:api
# In another terminal:
npm run dev:web
```

Configure `apps/api/.env` with the Supabase URL, publishable key and server-only secret key. Configure `apps/web/.env` using `apps/web/.env.example` with the project URL, publishable key and API base URL. The web app must only receive the publishable key; never put a Supabase secret/service-role key in browser code or commit an environment file.

The platform administrator sign-in route is `http://localhost:5173/control/sign-in` and is omitted from public navigation. Administrator accounts must be provisioned by a trusted operator; public sign-up and self-assignment of platform roles are not available. The authenticated farm workspace is available at `http://localhost:5173/farm`; it requires an owner/member account created through the approved farm onboarding process.

Web: http://localhost:5173  
API: http://localhost:5000  
Health: http://localhost:5000/api/v1/health/live

Apply migrations only to the dedicated AquaCulture Supabase project after reviewing the SQL and confirming the target project.

## Milestone status
The platform includes public farm application intake, a tenant-scoped farm workspace, owner-managed staff invitations and permissions, water-change schedules and alerts, a data-driven farm dashboard, production costing, auditable direct-expense reversals, operational reports, and marketplace listings and ordering. See [architecture](docs/architecture.md), [farm operations](docs/farm-operations.md), [production costing](docs/production-costing.md), [financial reconciliation](docs/financial-reconciliation.md), [permissions](docs/permissions.md), [database migrations](docs/database-migrations.md), [testing](docs/testing.md), and [marketplace](docs/marketplace.md).
# Marketplace

Marketplace architecture, routes, authorization, order lifecycle and verification notes are in [docs/marketplace.md](docs/marketplace.md).
