# Role model

- **Platform administrator:** reviews applications, verifies manual payment, creates farms and owner accounts, and manages activation. The platform role is assigned server-side in Supabase `app_metadata`.
- **Farm owner:** exactly one per farm; manages farm settings, invitations, and staff permissions. Ownership changes remain a platform operation.
- **Farm manager:** invited by the owner. Access to operational modules is delegated with explicit boolean permission keys documented in `farm-operations.md`. Managers cannot invite or manage other staff.
- **Farm worker:** invited by the owner with assigned operational permissions. Workers cannot edit their own permissions. Invitation acceptance, permission updates, deactivation, and revocation are checked by owner-only database functions and audited.
- **Marketplace customer:** separate from farm membership; public marketplace access must not expose private farm operations or finances.

Authorization must be checked server-side and in PostgreSQL RLS. Hiding a UI control is not authorization.

The operations migration gives owner memberships full access within their own farm and requires matching delegated permission keys for managers/workers. Its database RPCs re-check membership and capability; tenant scope always comes from the signed-in user's active membership.
