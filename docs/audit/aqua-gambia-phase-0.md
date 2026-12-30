# Aqua Gambia foundation status

This document describes the current local branch foundation. It is not a statement about hosted database migration state.

## Product structure

- The public site has Home, About Us, Products, Services, Gallery, and Contact.
- `/farm` is the only private frontend workspace.
- Staff & Access is available to the verified administrator inside the farm workspace.
- Operational modules reuse the existing farm schema and APIs. Planned modules may show a navigation placeholder until their own implementation phase.
- Population information belongs on Home / Overview; no separate population navigation item is exposed.

## Retired application surfaces

Marketplace and customer components, the onboarding API, platform application/payment routes, and the separate platform administration frontend have been removed from active mounts. Historical migrations and tables remain because removing or rewriting schema objects without reconciling hosted migration history could break dependencies or delete retained data.

`202701070001_retire_platform_marketplace_access.sql` revokes browser roles' grants and policies for legacy marketplace/customer tables and retires marketplace RPC execution without dropping objects or rows. It also prevents new cash transactions from referencing marketplace orders while preserving existing transaction rows. This migration is local and unapplied.

## Authentication and database limits

The API requires a Supabase-verified token. The administrator must match `AQUAGAMBIA_ADMIN_EMAIL` and trusted `PLATFORM_ADMIN` app metadata. Staff require administrator authorization, active status, trusted staff metadata, and an active farm membership. Public registration is disabled. The platform administrator's Auth account is not modified by this refactor.

No hosted database connection was made. The hosted migration ledger, existing catalog state, and current Auth-user inventory remain unverified. Before applying migrations, perform an authorized read-only ledger/catalog preflight; do not reapply files blindly.
