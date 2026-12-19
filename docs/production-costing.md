# Production costing

## Current implementation

Production costing is batch-based: each stocking event creates one batch. Farm requests resolve membership on the server and the database RPCs independently derive the active farm from `auth.uid()`. The API does not accept a farm ID.

Feed receipts are recorded by package and lot. Mass is normalized to kilograms (`g = 0.001 kg`, `lb = 0.45359237 kg`); litres remain a separate unit and are never converted to mass. Lots retain package price, total purchase amount, normalized unit cost, supplier, purchase date, formulation, pellet size and remaining quantity.

FIFO feeding locks the pond and eligible lot rows, selects matching feed name/type/formulation/pellet size and compatible unit, and consumes lots ordered by purchase date then ID. A lot purchased after the feeding timestamp is ineligible. Any insufficient-stock or allocation error rolls back the event, lot balances, consumption links and cost ledger writes. Cost rounding is cumulative per lot so the final consumption reconciles to the receipt amount.

An explicit live batch receives the full feeding cost. Otherwise the RPC splits cost and feed quantity by live population across active batches in that pond. Amounts are rounded to cents and any remainder is assigned to the final batch in stable stocking order. Closed and empty batches are excluded. The feeding stores its population snapshot, cost per live fish and allocation method.

Mortality and harvest lock the pond before validating population. An explicit cohort is used when supplied; otherwise removals draw from oldest live cohorts. Mortality cost is computed as the cohort's current remaining cost per live fish and recorded as a loss. Harvest cost moves out of work in progress into a harvest record and ledger entry. Weight is optional; cost per kilogram remains null without weight. Unknown mortality cause is recorded as `Unknown or undetermined`.

Direct production expenses require a specific open batch. They are stored separately from feed inventory purchases and cash expenses. The expense is added once to the batch ledger. No general overhead is silently spread across ponds.

## Historical records

The corrective migration replays existing population movements in database creation order. Negative movements are assigned oldest-live-first; positive adjustments are linked to a cohort only to reconcile population and make cost history incomplete. Prior feed records do not have purchase-lot costing, so affected cohorts are marked incomplete. The dashboard hides remaining cost and per-fish averages for incomplete cohorts instead of treating reconstructed costs as verified.

## API

All endpoints require a bearer token and the relevant farm permission:

| Method | Path | Permission | Behavior |
| --- | --- | --- | --- |
| POST | `/api/v1/farm/operations/feed-lots` | `inventory.write` | Receive a package lot |
| GET | `/api/v1/farm/operations/feed-lots` | `feeding.read` | List farm lots in FIFO order |
| POST | `/api/v1/farm/operations/feeding` | `feeding.write` | Consume FIFO lots and allocate cost |
| POST | `/api/v1/farm/operations/feeding/manual` | `feeding.write` | Record explicitly uncosted feed use and flag affected batch costs incomplete |
| GET | `/api/v1/farm/operations/feeding/:id/lots` | `feeding.read` | Show lot-level consumption |
| GET | `/api/v1/farm/operations/production-costs` | `financial_reports.read` | List batch summaries; optional `pondId` filter |
| GET | `/api/v1/farm/operations/production-costs/daily?day=YYYY-MM-DD` | `reports.read` | List actual feeding costs for one day; optional `pondId` |
| GET | `/api/v1/farm/operations/production-costs/period?from=...&to=...&granularity=day|week|month` | `financial_reports.read` | Aggregate ledger entries by transaction date; maximum two-year interval |
| GET | `/api/v1/farm/operations/production-costs/reconciliation` | `financial_reports.read` | List feed-lot and complete-batch discrepancies without auto-adjustments |
| GET | `/api/v1/farm/operations/production-costs/export.csv` | `financial_reports.read` | Export up to 500 batch summaries as CSV |
| GET | `/api/v1/farm/operations/production-costs/mortality` | `financial_reports.read` | List mortality events with cohort allocations and completeness |
| GET | `/api/v1/farm/operations/production-costs/harvest` | `financial_reports.read` | List harvest cost, weight, cost/fish and cost/kg |
| POST | `/api/v1/farm/operations/production-costs/expenses` | `production_cost.write` | Add a direct batch expense |
| GET | `/api/v1/farm/operations/production-costs/expenses` | `financial_reports.read` | Paginated expense history with correction records and optional filters |
| POST | `/api/v1/farm/operations/production-costs/expenses/:id/reversals` | `production_cost.write` | Append a signed, idempotent reversal while the batch cost is complete and untransferred |
| GET | `/api/v1/farm/operations/production-costs/expenses/export.csv` | `financial_reports.read` | Export up to 500 expenses and their reversal entries |

## Known gaps

This is not a complete farm accounting system. Shared pond expenses, configurable overhead allocation, purchase payment status, sales/profit reporting, cash-ledger reconciliation and feed-conversion ratios are not implemented. Expense corrections are append-only signed reversals with an idempotency key. For safety, an expense can only be reversed while its batch cost is complete, open, and has no mortality or harvest transfers. After production cost has been allocated to mortality or harvest, correction requires a more detailed reallocation workflow. The reconciliation readout and CSV exports do not reconcile cash or revenue. Harvest selling price is informational and does not establish realized revenue or profit. Database behavior and concurrency still require execution against a disposable local Supabase/PostgreSQL environment.

The pre-costing pooled inventory receipt, feeding and mortality/harvest RPCs have had authenticated execution revoked. Pooled inventory receipt API calls return `410 Gone`; callers must use feed-lot receipts. Manual feeding remains available through its explicit uncosted route.
