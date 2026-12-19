# Farm operations

The farm operations area is available inside `/farm`. It uses the existing Express API, Supabase Auth access token, PostgreSQL and RLS policies. Every record is scoped to the active farm membership resolved on the server; request bodies never select a farm.

## Operational schema

- `fish_species`: farm-owned species catalog. Deactivation preserves history. Stocking, mortality, harvest and population movements use restrictive species foreign keys, so a species referenced by production history cannot be deleted.
- `stocking_events`, `mortality_events`, `harvest_events`: immutable source records for adding/removing fish.
- `operational_population_movements`: append-only signed quantity ledger. Current count is the sum of movement deltas per farm, pond and species.
- `population_adjustments`: reasoned correction records. The adjustment RPC adds its own signed ledger entry under a pond row lock; users never set a computed count.
- `feed_inventory` and `feeding_events`: farm-scoped inventory and feeding history. Receiving stock is atomic; a feed event optionally decrements a matching inventory item in the same transaction.
- `water_quality_readings`, `water_quality_thresholds`: timestamped readings and per-farm configured ranges. Metrics without a configured threshold show no warning claim.
- All operational tables have farm foreign keys, RLS and farm/date query indexes. Event records retain timestamps, creator IDs and audit log entries.

Operational event history is append-only in this release. Correct a fish count with an auditable population adjustment. Corrections to financial or descriptive event details should be represented by a new correction workflow before enabling event edits; do not update the ledger directly.

Typical write bodies use camelCase: species accepts `commonName`, `scientificName`, `description`, and `farmingNotes`; stocking accepts `pondId`, `speciesId`, positive integer `quantity`, ISO `stockedAt`, optional `initialAverageWeightG` and `supplier`, and nonnegative `purchaseCost`; feeding accepts `pondId`, `feedType`, positive `quantity`, `unit`, ISO `fedAt`, `cost`, `observations`, and optional `inventoryId`; water readings accept `pondId`, ISO `measuredAt`, one or more metric values, and `observations`; mortality accepts pond/species IDs, positive integer quantity, ISO `occurredAt`, `suspectedCause`, and `observations`; harvest accepts pond/species IDs, positive integer quantity, ISO `harvestedAt`, and `notes`. Inventory receipts accept feed type, unit, positive quantity, and nonnegative unit cost. Population adjustments accept pond/species IDs, nonzero signed `quantityDelta`, and a reason.

## API

Every route below requires `Authorization: Bearer <Supabase access token>`. Lists return `{ success, records, page, limit, total }` and are capped at 100 records per page. Writes return `{ success: true, ... }`; validation errors are `400`, permission errors `403`, missing farm-scoped records `404`, and duplicate conflicts `409`.

| Method | Path | Purpose |
| --- | --- | --- |
| GET, POST | `/api/v1/farm/operations/species` | List or create species |
| PATCH, POST | `/api/v1/farm/operations/species/:id` and `/:id/deactivate` | Edit or deactivate species |
| GET, POST | `/api/v1/farm/operations/stocking` | Stocking history and atomic stocking transaction |
| GET, POST | `/api/v1/farm/operations/feeding` | Feeding history and inventory-aware feeding transaction |
| GET, POST | `/api/v1/farm/operations/inventory` | List inventory and atomically receive more stock |
| GET, POST | `/api/v1/farm/operations/water-quality` | Readings and measurement creation |
| GET, PUT | `/api/v1/farm/operations/water-quality/thresholds` | Read or configure farm metric thresholds |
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

Platform administrators do not gain farm membership from their platform role. Marketplace customers have no operations access. No endpoint in this module creates users or changes membership permissions; workers cannot change their own role or permissions.

## Population and inventory rules

Population is computed as stocking minus mortality and harvest plus or minus audited adjustments. The stock, mortality, harvest and adjustment RPCs lock the pond row before checking and appending the movement. That serializes simultaneous count changes and prevents a negative balance. Population adjustments require a nonzero signed delta and a reason.

Inventory receipts add to an existing farm/feed/unit balance atomically. Feeding can omit inventory tracking for a manual record, or choose an inventory item. When selected, the database locks that inventory row, verifies matching feed type and unit and sufficient quantity, subtracts stock and inserts the feeding event in one transaction. Failure rolls back both changes. Unit conversions are not implicit.

## Water thresholds

Thresholds are configured per farm and metric by a delegated manager or owner. A reading outside its configured minimum or maximum is marked for review. The application does not supply universal scientific ranges; farm operators should select ranges appropriate to species, life stage, measurement method and local expert guidance.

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
10. Test delegated manager and worker accounts with permissions both granted and absent; test platform admin and marketplace customer accounts without farm membership.

## Local checks

At repository root run `npm test`, `npm run lint`, `npm run build`, `npm --prefix apps/api audit`, and `npm --prefix apps/web audit`. Database RLS/constraint and concurrency checks require Supabase CLI plus Docker or an isolated PostgreSQL/Supabase database. Never target the connected project during local validation.
