# Historical database foundation

The earliest migrations introduced a platform-style schema that included farm applications and membership-scoped operational records. That schema is retained because later farm operations and historical migration dependencies refer to it. Its presence does not mean public onboarding, multi-farm administration, or marketplace features are active in the Aqua Gambia application.

## Current product use

- `farms`: the single Aqua Gambia farm record. The administrator-only initialization RPC creates it together with the required administrator owner membership if no farm record exists.
- `farm_memberships`: the administrator owner membership and administrator-authorized staff memberships.
- Farm operation tables: ponds, stocking, transfers, feeding, inventory, water quality, mortality, harvest, costing, finance, reports, and audit records.
- Historical application/customer/marketplace tables: retained in the schema until a separately reviewed data-retention and migration-history decision. The new retirement migration revokes browser-role access without dropping those objects or deleting rows.

The hosted migration history and catalog were not read in the foundation cleanup. Do not apply or replay migrations without a read-only comparison against that project.
