# Role model

- **Platform administrator:** reviews applications, verifies manual payment, creates farms and owner accounts, and manages activation. The platform role is assigned server-side in Supabase `app_metadata`.
- **Farm owner:** exactly one per farm; manages farm settings and creates managers/workers. The foundation lets owners manage non-owner memberships; ownership changes remain a platform operation.
- **Farm manager:** created by the owner. Access to operational modules is delegated with explicit boolean permission keys documented in `farm-operations.md`. Managers cannot create other managers.
- **Farm worker:** receives assigned operational permissions from an authorized farm owner or manager workflow. Workers cannot edit their own permissions; this milestone adds no public staff invitation or permission-changing endpoint.
- **Marketplace customer:** separate from farm membership; public marketplace access must not expose private farm operations or finances.

Authorization must be checked server-side and in PostgreSQL RLS. Hiding a UI control is not authorization.

The operations migration gives owner memberships full access within their own farm and requires matching delegated permission keys for managers/workers. Its database RPCs re-check membership and capability; tenant scope always comes from the signed-in user's active membership.
