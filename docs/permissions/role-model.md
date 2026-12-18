# Role model

- **Platform administrator:** reviews applications, verifies manual payment, creates farms and owner accounts, and manages activation. The platform role is assigned server-side in Supabase `app_metadata`.
- **Farm owner:** exactly one per farm; manages farm settings and creates managers/workers. The foundation lets owners manage non-owner memberships; ownership changes remain a platform operation.
- **Farm manager:** created by the owner. Access must be delegated by module/action. Managers cannot create other managers. This foundation intentionally does not grant manager operational write access.
- **Farm worker:** created by the owner or a delegated manager in a later milestone. Workers cannot edit their own permissions.
- **Marketplace customer:** separate from farm membership; public marketplace access must not expose private farm operations or finances.

Authorization must be checked server-side and in PostgreSQL RLS. Hiding a UI control is not authorization.
