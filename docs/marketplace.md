# AquaCulture marketplace

## Architecture

The public React marketplace is served at `/marketplace`. Supabase Auth supplies customer sessions and the existing farm workspace identity. Express exposes `/api/v1/marketplace`; the marketplace never accepts a farm ID from a listing form. It resolves the user's active farm membership and the database checks the farm's approved application and active status before any listing can be published or ordered.

The schema is added by `supabase/migrations/202701030001_marketplace_foundation.sql`. It creates listings and private image metadata, explicit public contact settings, a customer checkout parent, one farm order per farm, order lines and status history, and listing reports. Product images live in the private `marketplace-products` Storage bucket. Upload intents are limited to JPEG, PNG and WebP up to 5 MB; clients upload using short lived signed upload tokens. Public listing responses use signed image URLs.

## Routes

Public marketplace routes:

- `GET /api/v1/marketplace/listings` — filtered, paginated eligible listings.
- `GET /api/v1/marketplace/listings/:listingId` — listing, approved farm and explicitly visible contact methods.

Authenticated customer routes:

- `POST /api/v1/marketplace/orders` — atomically creates a checkout and farm orders.
- `GET /api/v1/marketplace/orders` — own orders and status history.
- `POST /api/v1/marketplace/orders/:orderId/transitions` — customer cancellation while submitted.
- `POST /api/v1/marketplace/listings/:listingId/reports` — submit a listing report.

Farm-owner and delegated manager routes are under `/api/v1/marketplace/farm`. They cover species, listing CRUD/status, image upload and removal, public contact settings, and incoming orders. A manager needs the explicit `marketplace.manage` permission; only owners can change public contact settings.

Administrator routes are under `/api/v1/marketplace/admin` and pass through the existing `app_metadata.platform_role = PLATFORM_ADMIN` middleware. They provide counts, listing moderation, order oversight and report review. Public navigation has no administrator link; the sign-in route is `/control/sign-in`.

## Order lifecycle and stock

Payment is arranged directly between customer and farmer. New orders use `NOT_RECORDED`; the marketplace does not claim payment. `marketplace_submit_checkout` is a security-definer transaction that validates the authenticated customer, idempotency key, current listing and farm eligibility, supported fulfilment, minimum quantity, and stock. It locks listing rows in a stable order and decrements stock before returning. Multi-farm checkouts create separate farm orders under one customer checkout. Rejection or permitted customer cancellation returns each reservation once using `stock_released_at`. Status changes are checked and recorded in status history with the actor and timestamp.

## Local verification

From the repository root run:

```powershell
npm test
npm run lint
npm run build
```

The migration is not applied by the application or to production. Validate it against the project's isolated local Supabase database before use. No customer fixtures or live farm records are included in the migration.

## Current limitations

- The SQL migration and RLS/storage policies need execution against a local Supabase instance; the Supabase CLI and PostgreSQL client are not installed in the current environment, so database behavior, concurrent ordering and RLS cannot be reported as runtime-verified here.
- The first version provides quantity-based checkout, collection or farm-arranged delivery and direct farmer contact. It does not take payment, promise delivery, or run an expiry scheduler.
