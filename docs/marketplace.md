# AquaCulture marketplace

## Architecture

The public React marketplace is served at `/marketplace`. Visitors can browse, search, filter, view product details, and manage a local browser cart without signing in. Supabase Auth supplies customer sessions and the existing farm workspace identity. Customer registration uses the customer account form and does not create a farm membership. Express exposes `/api/v1/marketplace`; the marketplace never accepts a farm ID from a listing form. It resolves the user's active farm membership and the database checks the farm's approved application and active status before any listing can be published or ordered.

The schema is added by `supabase/migrations/202701030001_marketplace_foundation.sql`. It creates listings and private image metadata, explicit public contact settings, a customer checkout parent, one farm order per farm, order lines and status history, and listing reports. Product images live in the private `marketplace-products` Storage bucket. Upload intents are limited to JPEG, PNG and WebP up to 5 MB; the server generates farm/listing-scoped paths and issues short-lived signed upload tokens only after confirming an active owner or delegated marketplace manager. Completion repeats that membership/listing check, validates the exact path and uploaded object metadata when available, then inserts image metadata. Public listing responses use signed image URLs.

## Routes

Public marketplace routes:

- `GET /api/v1/marketplace/listings` - filtered, paginated eligible listings.
- `GET /api/v1/marketplace/filters` - species and farm locations represented by published, available listings.
- `GET /api/v1/marketplace/listings/:listingId` - listing, approved farm and explicitly visible contact methods.

Authenticated customer routes (authentication is required only for orders, reports, and order history):

- `POST /api/v1/marketplace/orders` - atomically creates a checkout and farm orders.
- `GET /api/v1/marketplace/orders` - own orders and status history.
- `POST /api/v1/marketplace/orders/:orderId/transitions` - customer cancellation while submitted.
- `POST /api/v1/marketplace/listings/:listingId/reports` - submit a listing report.
- `GET /api/v1/marketplace/notifications` - list notifications owned by the signed-in user and return the unread count.
- `PATCH /api/v1/marketplace/notifications/:notificationId/read` and `POST /api/v1/marketplace/notifications/read-all` - persist read state.

Farm-owner and delegated manager routes are under `/api/v1/marketplace/farm`. They cover species, listing CRUD/status, image upload and removal, public contact settings, and incoming orders. A manager needs the explicit `marketplace.manage` permission; only owners can change public contact settings.

Administrator routes are under `/api/v1/marketplace/admin` and pass through the existing `app_metadata.platform_role = PLATFORM_ADMIN` middleware. They provide counts, listing moderation, order oversight and report review. Public navigation has no administrator link; the sign-in route is `/control/sign-in`.

## Guest cart and checkout authentication

Guest cart items are stored in browser local storage and survive refreshes and the customer sign-in/registration redirect. Browsing, searching, filtering, product details, and cart edits do not require an account. Selecting "Proceed to checkout" opens the customer account form with a constrained `next=checkout` value. Only the supported internal return destination is accepted; arbitrary return URLs are ignored. Successful sign-in or registration returns to the cart checkout. If email confirmation is required, its redirect returns to the checkout route and the local basket remains available in that browser. The API independently requires a valid Supabase access token and calculates prices, farm orders, and stock reservations in PostgreSQL.

## Order lifecycle and stock

Payment is arranged directly between customer and farmer. New orders use `NOT_RECORDED`; the marketplace does not claim payment. `marketplace_submit_checkout` is a security-definer transaction that validates the authenticated customer, idempotency key, current listing and farm eligibility, supported fulfilment, minimum quantity, and stock. It locks listing rows in a stable order and decrements stock before returning. Multi-farm checkouts create separate farm orders under one customer checkout. Rejection or permitted customer cancellation returns each reservation once using `stock_released_at`. Status changes are checked and recorded in status history with the actor and timestamp.

The farm workspace presents incoming orders in a responsive table with payment status displayed separately from fulfilment status. Customer order history also identifies the farm and lists payment, fulfilment and order status independently. The `NOT_RECORDED` payment value is rendered as “Not recorded”; completion does not update payment. Farm public contact controls remain owner-only and are opt-in. Marketplace reports use the authenticated report endpoint from a cancellable modal. Product image metadata remains associated with listings in the private bucket; listing responses mint signed URLs after the existing eligibility checks.

Species and location filter options are loaded from published listings with positive available stock and eligible active farms. The application-wide toast layer supports dismissible success, error, warning and information feedback. Farm profile, pond, contact and marketplace report flows use toast feedback alongside their existing inline error/status messaging. The farm navigation retains the authenticated farm name, a locally persisted theme preference and a safe-area-aware mobile navigation bar.

## Local verification

From the repository root run:

```powershell
npm test
npm run lint
npm run build
npm --prefix apps/api audit
npm --prefix apps/web audit
```

The migration is not applied by the application or to production. Validate it against an isolated local Supabase database before use. No customer fixtures or live farm records are included in the migration.

API code is CommonJS and has no separate compile/build script; `npm --prefix apps/api test` exercises the API modules. The frontend production build is run with `npm --prefix apps/web run build`.

## Limitations

Delivery pricing is added by `supabase/migrations/202701040001_marketplace_delivery_pricing.sql`. Farm owners and delegated marketplace managers configure delivery availability and a fixed GMD fee per listing (zero means free). The checkout endpoint rejects client-supplied fee fields. The checkout RPC reads fees from locked listing rows, charges zero for collection, and snapshots each line's fee plus the farm-order aggregate. Existing multi-farm splitting, idempotency, stock decrement and release rules remain in the database transaction. Validate this migration against an isolated Supabase database before deployment; it has not been applied to production.

Persistent user notifications are added by `supabase/migrations/202701040002_user_notifications.sql`. Triggers create deduplicated notifications for farm marketplace order submissions, order status changes, and farm application changes for trusted platform administrators. RLS and API predicates scope reads and read-state updates to the authenticated user. The farm top bar polls every 30 seconds and supports marking one or all notifications read. Inventory and production events are not included because this repository has no existing alert event model to consume. The toast layer remains transient feedback and is separate from the notification centre. Checkout does not take payment, promise delivery, or run an expiry scheduler.
