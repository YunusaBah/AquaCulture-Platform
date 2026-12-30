# Aqua Gambia access model

## Platform administrator

The initial administrator is the Supabase Auth user whose verified email matches `AQUAGAMBIA_ADMIN_EMAIL` and whose trusted `app_metadata.platform_role` is `PLATFORM_ADMIN`. The administrator can access the farm workspace, initialize its single farm record, and manage staff.

## Staff

Staff accounts are created or authorized by the administrator. A staff session is accepted only when Supabase Auth verifies its token, trusted staff authorization metadata is set, and the user has an active `MANAGER` or `WORKER` membership on the active Aqua Gambia farm. Module permission keys are checked on API requests and in PostgreSQL RLS/RPC functions.

Staff cannot manage accounts, assign roles, alter their own permissions, or activate themselves after deactivation. Public registration is disabled. UI visibility is convenience only; the API and database enforce the access boundary.

The old tenant, marketplace, and customer roles in historical migrations are not part of the current product. Those migrations remain for schema history and are not an instruction to restore those features.
