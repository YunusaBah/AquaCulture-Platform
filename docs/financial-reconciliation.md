# Financial reconciliation status

The platform does not yet have a farm cash ledger or sales ledger. Therefore it cannot currently report cash expenditure, realized profit or a complete feed-purchase-to-production reconciliation. Harvest selling price is stored only as a field on the harvest event and must not be treated as verified revenue.

Available source data for a future reconciliation includes:

- `feed_purchase_lots`: package purchase amount and remaining stock by lot.
- `feed_consumption_lots`: FIFO quantity and cost consumed from each lot.
- `production_cost_ledger`: feed, fingerling, direct expense, mortality and harvest-cost entries by batch.
- `production_batches.remaining_cost`: remaining work-in-progress amount for batches whose `cost_complete` flag is true.
- `production_event_allocations`: quantity and cost assigned to mortality and harvest events; null cost means the cohort cost was incomplete.

Reconciliation invariants should compare lot quantity purchased minus remaining to lot consumption; consumed feed cost to feed ledger allocations; and complete batch cost additions minus recognized mortality and harvest transfers to remaining batch cost. Incomplete batches must be reported separately. No automatic adjustment is made when a comparison differs.

The database reconciliation report is a bounded diagnostic, not a cash reconciliation. Expense reversals are append-only, idempotent, and recorded as signed ledger adjustments. They are limited to complete open batches without mortality or harvest transfers; other cases are rejected to avoid inventing a reallocation. Cash and sales ledgers, farm overhead allocation and realized-profit reporting remain unimplemented. Batch-summary and direct-expense CSV exports exist, but they are not financial statements.
