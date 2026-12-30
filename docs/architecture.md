# Aqua Gambia architecture

Aqua Gambia is a single-farm fish farming business website and private management workspace.

- React and Vite serve the six-section public website and the authenticated `/farm` workspace.
- Supabase Auth manages sign-in. The API validates bearer tokens with Supabase Auth and derives identity from the verified user.
- The configured email and trusted `app_metadata.platform_role` claim are both required for the initial administrator.
- Staff require an administrator-created authorization record, trusted staff metadata, an active manager/worker farm membership, and an active farm.
- Express enforces administrator and module checks before protected operations. PostgreSQL RLS and guarded RPCs provide database-side enforcement.
- The browser only receives a Supabase publishable key. Secret/service-role credentials remain server-side.
- Farm operational records remain in the existing schema and migrations. Retired marketplace/onboarding objects are kept in historical schema; the client-access retirement migration does not delete their tables or rows.

The migration ledger on the hosted project has not been read during this local-only task. Do not infer hosted migration state from local filenames or replay this directory blindly. Complete a read-only migration-history/catalog comparison before planning application.
