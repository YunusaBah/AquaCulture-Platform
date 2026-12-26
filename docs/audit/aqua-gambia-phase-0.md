# Aqua Gambia Phase 0 foundation audit

## Baseline

- Feature branch: `refactor/aqua-gambia-foundation-cleanup`
- Base: `origin/main` at `46fdf78` (fetched before the branch was created)
- Initial worktree: clean; no local changes were overwritten.
- Frontend: React 19 and Vite in `apps/web`; farm workspace is assembled in `FarmPage.jsx` with operational panels in `FarmOperations.jsx`.
- API: Express in `apps/api`; farm, staff, admin, application and marketplace route groups use Supabase authentication and database policies.
- Database: versioned SQL migrations under `supabase/migrations`; no migration or production database object was changed in Phase 0.

## Active interface changes

The farm workspace now groups the exact requested navigation modules under Home, Farm Operations, Resources, Finance & Business, People & Administration, and Insights & Website. Existing owner and permission checks still filter modules for staff. The obsolete population, stocking, species, water changes, costing, marketplace, and farm settings entries are not in the active navigation. Existing operational views remain available where they map to the new structure. Sales and Website Management have navigation shells for their later module work.

The public home no longer offers farm applications, onboarding, marketplace shopping, customer accounts, or checkout. Marketplace and platform admin pages are no longer mounted in the frontend router. The public site has Home, About Us, Products, Services, Gallery and Contact Us anchors, with the existing cinematic landing presentation retained.

Mobile quick access still uses the existing `MobileFarmNav` drag, swap and More menu. Its defaults are Home, Ponds, Feeding and Cash & Finance. User-stored selections are filtered against the currently authorized module list. The desktop sidebar keeps its collapse behavior and now displays the requested groups. The topbar keeps notifications, theme switching and sign out, and identifies the farm and signed-in user.

Reusable `FormRows` and `DataTable` components establish aligned form rows and ten-record pagination with loading, error, empty and mobile overflow states. They are foundations for subsequent module work and do not replace existing module forms in this phase.

## Retained dependencies and database safety

- Supabase authentication, owner/staff membership and permission checks remain in place.
- The notification API is currently served by the marketplace router at `/api/v1/marketplace/notifications`. Its presentation remains available, but navigation no longer depends on marketplace pages. Moving these endpoints to a notification route group should be done as a separate API change with compatibility tests.
- Marketplace, customer, farm application, platform admin, payment approval, farm onboarding and marketplace SQL objects remain in the backend/migrations for historical and dependency safety. They are not mounted as active web pages by this frontend.
- No migration, table, function, Auth user, farm row, stock record, fish population or historical financial record was dropped, truncated or rewritten.
- The existing `marketplace.manage` permission remains accepted by the API for backwards compatibility, but it is no longer offered in the staff permission editor.

## GitHub CI baseline

The latest public run on `main` at the audit time was run `51692492734` for `46fdf78` (25 Dec 2026). Its web and API jobs failed during their test steps, and the database job failed while starting the isolated Supabase database. `gh` is not installed here; job conclusions were checked through GitHub's public Actions API. The local test failures came from contract assertions using migration names and customer checkout expectations that had since changed in the current migration history. Tests now reference the migration filenames present on `main` and assert the current customer-profile checkout contract. The local API and web suites now pass. Docker is not installed, so the isolated database job remains unverified locally.

The open PR list included #6, #7 and #8 for table header and mobile navigation polish, plus #18 for marketplace cart animation. The foundation branch keeps the existing table and mobile navigation styling while removing the marketplace cart from the mounted frontend routes; none of those PRs was merged or modified during this phase.

## Local checks

- API tests: 125 passed.
- Frontend tests: 18 passed.
- Frontend ESLint: passed.
- Frontend production build: passed.
- Database contract suite: not run because Docker is not installed.

## Remaining module work

Sales, Website Management, a dedicated Inventory workspace, and any missing operation screens need their own module phases. The API notification URL should be separated from marketplace routing without deleting old data or breaking current clients. Platform-level backend modules and SQL migrations should be retired only through reviewed compatibility analysis and versioned migrations.
