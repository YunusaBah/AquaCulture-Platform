# Farm operations

The farm operations area is available inside `/farm`. It uses the existing Express API, Supabase Auth access token, PostgreSQL and RLS policies. Every record is scoped to the active farm membership resolved on the server; request bodies never select a farm.

## Operational schema

- `fish_species`: farm-owned species catalog. Deactivation preserves history. Stocking, mortality, harvest and population movements use restrictive species foreign keys, so a species referenced by production history cannot be deleted.
- `stocking_events`, `mortality_events`, `harvest_events`: immutable source records for adding/removing fish.
- `fish_transfers`: append-only cross-pond movement records. A transfer debits the source production group by all fish sent, credits the destination with fish actually received, records transport losses, creates a linked destination cohort without creating a stocking event, and carries forward the proportional remaining production cost. Destination cohorts retain both their immediate parent and original stocking lineage.
- `production_batches`: each stocking and transfer creates a distinct cohort. Batches receive a sequential number within their permanent pond; transfer cohorts retain parent and origin lineage. Harvest and mortality may reduce a cohort to zero without closing it. Closure requires a separate confirmation and is recorded with actor and timestamp.
- `operational_population_movements`: append-only signed quantity ledger. Current count is the sum of movement deltas per farm, pond and species.
- `population_adjustments`: reasoned correction records. The adjustment RPC adds its own signed ledger entry under a pond row lock; users never set a computed count.
- `feed_purchase_lots`, `feed_consumption_lots`, and `feeding_events`: purchase-lot inventory and feeding history. FIFO consumption is atomic and valued from each eligible lot. A separate manual route records an explicitly uncosted event and marks affected batch costs incomplete.
- `water_quality_readings`, `water_quality_thresholds`: timestamped readings and per-farm configured ranges. Metrics without a configured threshold show no warning claim.
- `water_change_schedules`, `water_change_events`: per-pond interval, next due date and append-only water-change history. Changing a schedule does not rewrite past events.
- All operational tables have farm foreign keys, RLS and farm/date query indexes. Event records retain timestamps, creator IDs and audit log entries.

Operational event history is append-only for stocking, transfers, harvest and mortality. Fish transfers are recorded through `POST /api/v1/farm/operations/transfers`; read history through `GET /api/v1/farm/operations/transfers`. The write requires `stocking.write` and population visibility requires `population.read`. The source cohort is selected explicitly, the destination pond must differ, and the database locks both ponds in deterministic order before changing either population. Transport losses are included in the source debit and separately costed as mortality; only the received quantity becomes a destination cohort. Correct a fish count with an auditable population adjustment. Pond lifecycle rows come from `get_farm_pond_lifecycle`; counts are derived from cohort and movement records, not user-entered totals. A zero-count batch remains open until `POST /api/v1/farm/operations/production-batches/:id/close` receives `{ "confirm": true }` from a user with `stocking.write`.

Daily feeding uses `POST /api/v1/farm/operations/feeding/daily` with `pondId`, `feedLotId`, positive `quantityGrams`, `fedAt`, and an observation of `Normal`, `Low` or `High`. The lot ID selects the actual product identity (feed name, type, formulation and pellet size); the costing RPC consumes compatible purchase lots FIFO under row locks. The endpoint does not accept a batch ID or financial cost. The database rejects feeding without an eligible live batch or sufficient compatible inventory. Ordinary `feeding.read` permission can read operational feed lot identity and remaining quantity; purchase prices and unit costs are excluded from that response.

FIFO daily feeding entries can be edited with `PUT /api/v1/farm/operations/feeding/:id`. The form only sends feed lot, grams, observation and date; pond and original production batch allocations stay fixed. The database locks the event and pond, restores the exact prior lots, reconsumes the selected product FIFO, and reconciles the same batch cost allocations atomically. Each edit stores before/after event, inventory and batch allocation snapshots with editor identity and timestamp. Edits are rejected when later cohort activity or later use of the original lots would require a historical cost replay; those records remain unchanged until a replay workflow is available.

Typical write bodies use camelCase: species accepts `commonName`, `scientificName`, `description`, and `farmingNotes`; stocking accepts `pondId`, `speciesId`, positive integer `quantity`, ISO `stockedAt`, optional `initialAverageWeightG` and `supplier`, and nonnegative `purchaseCost`; FIFO feeding accepts `pondId`, `feedName`, `feedType`, positive `quantity`, mass or litre `unit`, ISO `fedAt`, observations, and an optional `batchId`. It does not accept a client-supplied cost. Manual feeding has a separate route and is explicitly uncosted. Feed-lot receipts accept package name/type, package size and unit, package count, package price, purchase date and optional supplier/lot details. Water readings accept `pondId`, ISO `measuredAt`, one or more metric values, and `observations`; mortality accepts pond/species IDs, positive integer quantity, ISO `occurredAt`, `suspectedCause`, and `observations`; harvest accepts pond/species IDs, positive integer quantity, ISO `harvestedAt`, and `notes`. Population adjustments accept pond/species IDs, nonzero signed `quantityDelta`, and a reason.

## API

Every route below requires `Authorization: Bearer <Supabase access token>`. Lists return `{ success, records, page, limit, total }` and are capped at 100 records per page. Writes return `{ success: true, ... }`; validation errors are `400`, permission errors `403`, missing farm-scoped records `404`, and duplicate conflicts `409`.

| Method | Path | Purpose |
| --- | --- | --- |
| GET, POST | `/api/v1/farm/operations/species` | List or create species |
| PATCH, POST | `/api/v1/farm/operations/species/:id` and `/:id/deactivate` | Edit or deactivate species |
| GET, POST | `/api/v1/farm/operations/stocking` | Stocking history and atomic stocking transaction |
| GET | `/api/v1/farm/operations/pond-lifecycle` | Farm-scoped pond counts and active batch sequence |
| POST | `/api/v1/farm/operations/production-batches/:id/close` | Confirm closure of a zero-fish batch |
| POST | `/api/v1/farm/operations/feeding/daily` | Record product-identified daily feed with FIFO valuation |
| GET | `/api/v1/farm/operations/transfer-batches` | Read active source cohorts without exposing financial fields |
| GET, POST | `/api/v1/farm/operations/transfers` | Read transfer history and atomically transfer fish between ponds |
| GET, POST | `/api/v1/farm/operations/feeding` | Feeding history and FIFO lot-valued feeding transaction |
| POST | `/api/v1/farm/operations/feeding/manual` | Record explicitly uncosted feeding; affected batches become incomplete |
| GET | `/api/v1/farm/operations/inventory` | Read legacy pooled inventory summary |
| POST | `/api/v1/farm/operations/inventory` | Retired; returns `410 Gone`; use feed-lot receipt |
| GET, POST | `/api/v1/farm/operations/feed-lots` | List and receive package-level feed purchase lots |
| GET, POST | `/api/v1/farm/operations/water-quality` | Readings and measurement creation |
| GET, PUT | `/api/v1/farm/operations/water-quality/thresholds` | Read or configure farm metric thresholds |
| GET | `/api/v1/farm/water/management` | Per-pond schedule status and latest out-of-configured-range readings |
| PUT | `/api/v1/farm/water/change-schedules` | Create or update a pond's 1–365 day interval and last-change basis |
| GET, POST | `/api/v1/farm/water/changes` | Paginated water-change history and record creation |
| GET | `/api/v1/farm/dashboard` | One-year-bounded SQL aggregates and chart series; finance values require explicit access |
| GET | `/api/v1/farm/staff` | Owner-only members, invitations and recent staff audit activity |
| POST | `/api/v1/farm/staff/invitations` | Send a Supabase Auth invitation for a manager or worker |
| POST | `/api/v1/farm/staff/invitations/:id/revoke` | Revoke a pending invitation; the auth account remains unable to join the farm |
| POST | `/api/v1/farm/staff/invitations/accept` | Invitee-only database activation after Supabase Auth acceptance |
| PUT, PATCH | `/api/v1/farm/staff/members/:userId/permissions` and `/status` | Owner-only permission and active-state management |
| GET, POST | `/api/v1/farm/operations/mortality` | Mortality history and validated transaction |
| GET, POST | `/api/v1/farm/operations/harvest` | Harvest history and population-reducing transaction |
| GET | `/api/v1/farm/operations/population` | Current counts with movement history |
| POST | `/api/v1/farm/operations/population/adjustments` | Audited signed count correction |
| GET | `/api/v1/farm/operations/reports` | Date, pond and species-filtered reports |
| GET | `/api/v1/farm/operations/activity` | Recent farm audit activity |

Date filters use ISO 8601 timestamps. History list routes accept `page`, `limit`, and `pondId`; reports accept `from`, `to`, `pondId`, and `speciesId`.

## Permission matrix

Owners have full access within their own farm. Managers and workers need matching boolean entries in their existing membership `permissions` JSON; the API checks these before database access, and RLS/RPC checks independently enforce the farm and permission. The accepted keys are:

| Capability | Permission key |
| --- | --- |
| Manage ponds | `ponds.manage` |
| Read catalog | `species.read` |
| Create, edit or deactivate species | `species.write` |
| Read or write stocking | `stocking.read`, `stocking.write` |
| Read or write feeding | `feeding.read`, `feeding.write` |
| Read or receive inventory | `feeding.read`, `inventory.write` |
| Read or write water readings | `water_quality.read`, `water_quality.write` |
| Configure water thresholds | `water_quality.manage` |
| Read or write mortality | `mortality.read`, `mortality.write` |
| Read or write harvest | `harvest.read`, `harvest.write` |
| Read population or adjust it | `population.read`, `population.manage` |
| Read reports and activity | `reports.read` |
| Read financial reports | `financial_reports.read` |
| Record direct expenses or corrections | `production_cost.write` |

Staff invitations, membership status and permission changes are only available to the farm owner. Manager and worker memberships cannot grant or edit their own permissions. Supabase Auth invitation delivery requires server-side `SUPABASE_SECRET_KEY` (or the service-role alias) and a valid project email/redirect configuration. The invitee accepts through the `/farm` login flow before their pending invitation creates an active membership.

Financial data has a separate `financial_reports.read` permission. It is not inherited from `reports.read`. Safe operational database views omit feed, stocking and harvest price columns; the underlying tables are not directly selectable by authenticated users. Owners retain all access. `production_cost.write` permits expense entries and guarded reversals but does not by itself grant financial report reads.

## Population and inventory rules

Population is computed as stocking minus mortality and harvest plus or minus audited adjustments. The stock, mortality, harvest and adjustment RPCs lock the pond row before checking and appending the movement. That serializes simultaneous count changes and prevents a negative balance. Population adjustments require a nonzero signed delta and a reason.

Feed-lot receipt records package price and a normalized quantity. Kilograms, grams and pounds are normalized to kilograms; litres remain a separate unit because feed density is not assumed. FIFO feeding locks the pond and eligible lots, verifies compatible feed attributes and sufficient stock, decrements lot balances and writes the event, lot consumption, allocations and cost ledger in one transaction. Failure rolls back the transaction. The legacy pooled-inventory receipt endpoint is retired; its read endpoint remains for compatibility while old stock is reviewed.

## Water thresholds

Thresholds are configured per farm and metric by a delegated manager or owner. A reading outside its configured minimum or maximum is marked for review. The application does not supply universal scientific ranges; farm operators should select ranges appropriate to species, life stage, measurement method and local expert guidance.

Water-change intervals are configured per pond and can be set from 1 to 365 days. Status is `DUE_SOON` within three days, `DUE_TODAY` on the due date, or `OVERDUE` after it. Critical reading alerts report the latest reading per pond/metric only when it falls outside a farm-configured threshold. No background polling runs; the water-management view loads the summary when opened or refreshed.

## Manual workflow

Use a dedicated test farm and test accounts after locally applying migrations to a disposable Supabase database:

1. Sign in as the farm owner at `/farm`; create at least two ponds and confirm the operations tabs load.
2. Create a species, edit its notes, deactivate another test species, and confirm deactivated species remain out of stocking choices.
3. Receive a feed type and unit into inventory. Record feed use against a pond with that inventory item, then try a quantity above available stock; the failed operation must leave both event history and inventory unchanged.
4. Stock fish into a pond and verify its species population. Record mortality and harvest; try removing more fish than remain and verify the API rejects it.
5. Submit two concurrent mortality requests whose combined amount exceeds the current population. At most the amount available can be accepted, and the balance must never be negative.
6. Add a population adjustment with a reason; verify the signed movement appears in history and changes the computed count.
7. Record water readings, configure a farm threshold, and verify only out-of-range metrics show a warning.
8. Filter reports by date, pond and species. Confirm the totals/history and activity match the records.
9. Sign in as a second farm's owner and try the first farm's record IDs. Lists must return only the second farm's data and foreign IDs must not disclose or change first-farm records.
10. Test delegated manager and worker accounts with permissions both granted and absent; test the configured administrator and unauthorized Auth accounts without active farm membership.

## Production costing (incremental costing release)

The production costing migrations add a distinct batch for each stocking event, purchase lots with normalized kg/litre quantities, FIFO feed consumption, batch cost allocations, and an append-only cost ledger. Mass packages are normalized to kg (`g × 0.001`, `lb × 0.45359237`); litres remain litres and cannot be consumed as mass. Unit cost is computed from the package purchase price and the normalized package quantity. A feeding locks eligible lots in purchase-date/ID order, requires the lot purchase date not to be after the feeding date, and commits the feed event, lot balance changes, consumption links and batch cost allocations together. Insufficient stock rolls back the transaction. The old caller-supplied feed cost is no longer used by the FIFO feeding route.

When a batch ID is supplied, feed cost is assigned to that live batch. Without one, cost is split among live batches in the pond in proportion to their population at allocation time; the final cent remainder is assigned deterministically so allocated amounts reconcile to the consumed feed cost. Empty and closed batches are excluded. The feed cost and consumed quantity are retained per batch and the ledger records the source feeding event.

Mortality and harvest RPCs serialize on the pond row and allocate to the specified batch or, when omitted, oldest live cohorts first. They decrement population and remaining cost in the same transaction. Mortality cost is recognized as a production loss. Harvest cost is retained on the harvest record and ledger; optional average weight or total weight enables a cost-per-kg calculation. Direct expenses currently require a specific open batch. Farm overhead and multi-pond allocations are intentionally not distributed without a configured rule.

Historical count movements are replayed against cohorts in chronological order. Negative movements are assigned oldest-live-first. Positive population adjustments are assigned only to reconcile the count and mark the affected cost history incomplete. Historical remaining cost is not considered reliable after mortality, harvest, or adjustments in the legacy system; the dashboard shows `Incomplete` rather than a per-fish or remaining cost for these batches. No missing historical feed usage or purchase cost is fabricated.

New costing endpoints (all require the current farm access token and existing permission checks):

| Method | Path | Purpose |
| --- | --- | --- |
| POST | `/api/v1/farm/operations/feed-lots` | Receive package-level feed lots |
| GET | `/api/v1/farm/operations/feed-lots` | List farm purchase lots |
| GET | `/api/v1/farm/operations/feeding/:id/lots` | Show FIFO lot consumption for a feeding |
| GET | `/api/v1/farm/operations/production-costs` | Batch cost summaries and completeness |
| GET | `/api/v1/farm/operations/production-costs/daily?day=YYYY-MM-DD` | Feeding and actual FIFO costs for a day |
| GET | `/api/v1/farm/operations/production-costs/mortality` | Mortality loss ledger entries |
| GET | `/api/v1/farm/operations/production-costs/harvest` | Harvest records with recorded cost and weight |
| POST | `/api/v1/farm/operations/production-costs/expenses` | Add a direct batch expense |

The farm operations UI includes a production costing summary, lot receipt form, direct batch expense form, FIFO feeding form and explicit uncosted feeding form. Values are displayed in GMD. The dashboard currently provides batch and lot tables; time-series charts, farm-overhead allocation, and cross-pond expense allocation are not included in this release.

Run `npm test`, `npm run lint`, `npm run build`, `npm --prefix apps/api audit`, `npm --prefix apps/web audit`, and `supabase test db` against a disposable local Supabase database. The pgTAP costing checks verify schema security, function privileges and constraints. Runtime FIFO/concurrency tests require the local database environment; do not use the linked/production project for migration validation.

## Local checks

At repository root run `npm test`, `npm run lint`, `npm run build`, `npm --prefix apps/api audit`, and `npm --prefix apps/web audit`. Database RLS/constraint and concurrency checks require Supabase CLI plus Docker or an isolated PostgreSQL/Supabase database. Never target the connected project during local validation.
