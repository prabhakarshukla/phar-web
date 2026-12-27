# Architecture Decision Records

Verification date: 2026-12-26. Free-tier figures marked "third-party" are pending
confirmation against the official documentation before any account is created.

## ADR-001: Vite + Vanilla JavaScript, HTML5, CSS3

**Decision:** Build the frontend with Vite, vanilla JavaScript, HTML5 and CSS3.

**Why:**
- Meets the stated preference: no React, Next.js, or unnecessary frameworks.
- Static output deploys directly to Cloudflare Pages with no server.
- Lowest complexity for a bilingual informational pharmacy site; easy to hand over to the
  owner or a future developer.

**Alternatives considered:**
- React / Next.js — rejected: adds build complexity, client-side routing and bundle size
  with no functional benefit for this scope.
- WordPress / CMS — rejected: not free-tier friendly at this scale, adds plugin/security
  surface, conflicts with "no unnecessary frameworks."

**Trade-offs:** No component framework; UI patterns are hand-rolled and must stay simple.

## ADR-002: Supabase (PostgreSQL + Auth + RLS)

**Decision:** Use Supabase as the backend: PostgreSQL database, Supabase Authentication,
Row Level Security.

**Free tier (per supabase.com/pricing.md, official):**
- Free plan: $0/month, 500 MB database per project.
- Free projects paused after 1 week of inactivity.
- Limit: 2 active projects per account.

**Third-party (pending official verification):**
- 1 GB file storage, 50,000 monthly active users, 5 GB egress, unlimited API requests.

**Why:**
- PostgreSQL with RLS satisfies the security requirements (public vs private separation,
  role-based enforcement, no client-side trust).
- Free tier is commercially usable and sufficient for a single-pharmacy dataset.
- Auth included; no custom password storage.

**Supabase-specific deployment note:**
Tables are placed in custom schemas `public_info` and `admin`. Supabase's auto-generated
API exposes only the `public` schema by default; both custom schemas must be added to the
project's exposed API schemas in the dashboard before the frontend can query them. This is
a one-time project setting (docs/architecture.md), not part of the migration SQL.

**Security-definer functions:**
Seven functions use `SECURITY DEFINER` with explicit `search_path = public, pg_temp`:
- `public.current_user_role()` — returns user's role (no input params, prevents impersonation)
- `public.current_user_is_active()` — returns whether user's profile is active
- `admin.set_updated_at()` — maintains `updated_at` on all tables
- `admin.stamp_updated_by()` — auto-stamps `updated_by = auth.uid()` on stock_records
- `admin.stamp_imported_by()` — auto-stamps `imported_by = auth.uid()` on stock_import_history
- `admin.protect_last_owner()` — prevents deleting/demoting the last active owner
- `public.handle_new_user()` — auto-creates profile on Auth signup, hardcodes `role = 'staff'`

None accept input parameters; `auth.uid()` is used internally. `EXECUTE` is revoked from
`PUBLIC` on all seven functions. Only `public.current_user_role()` and
`public.current_user_is_active()` grant `EXECUTE` to `authenticated`; the five
trigger-only functions revoke `EXECUTE` from `PUBLIC`, `anon`, and `authenticated`.

**RLS recursion elimination:**
Profile-role checks in policies use `public.current_user_role()` and
`public.current_user_is_active()` instead of direct subqueries on `admin.profiles`.
PostgreSQL does NOT automatically bypass RLS for ordinary subqueries — the SECURITY
DEFINER helpers are required to prevent infinite recursion.

**Last-owner protection:**
`admin.protect_last_owner()` trigger returns `OLD` for DELETE when allowed,
`NEW` for UPDATE when allowed, and raises an exception when the operation would leave
zero active owners. The count excludes the row being modified.

**Auto-stamp triggers:**
`stamp_updated_by` and `stamp_imported_by` triggers run `BEFORE INSERT OR UPDATE`.
`stamp_updated_by` sets `updated_by = auth.uid()` on INSERT and UPDATE.
`stamp_imported_by` sets `imported_by = auth.uid()` on INSERT and explicitly restores
`old.imported_by` on UPDATE so ownership cannot be spoofed or reassigned.

**Migration repeatability:**
The migration is one-time: `CREATE TABLE` without `IF NOT EXISTS`. Triggers use
`DROP TRIGGER IF EXISTS` before `CREATE TRIGGER` for repeatable trigger creation.

**Alternatives considered:**
- Firebase — rejected: NoSQL document model less natural for structured stock/licence data;
  free-tier pricing model differs.
- Self-hosted PostgreSQL + custom auth — rejected: hosting operations, patching and auth
  security are out of scope for a free-tier, low-maintenance project.
- Separate backend API — rejected: unnecessary abstraction; Supabase client covers the
  data layer directly.

**Trade-offs:** Vendor lock-in to Supabase; free project pauses after one week of
inactivity (acceptable for a low-traffic pharmacy site; owner must be aware).

## ADR-003: Cloudflare Pages

**Decision:** Host the static site on Cloudflare Pages.

**Free tier (per developers.cloudflare.com/pages/platform/limits, official):**
- Up to 20,000 files per site on the Free plan.

**Third-party (pending official verification):**
- 500 builds per month (account-wide), 1 concurrent build, 20-minute build timeout,
  100 custom domains per project.

**Why:**
- Free tier, commercially usable, static hosting matching the Vite output.
- Custom domains supported; simple Git-connected deploys.

**Alternatives considered:**
- Netlify / Vercel free tiers — viable alternatives; Cloudflare Pages chosen for the
  file-limit documentation above and single-account simplicity. No blocking reason to
  switch; revisit if build limits are hit.

**Trade-offs:** Build minutes and file counts are shared account-wide limits.

## ADR-004: No purchase-rate or selling-price fields

**Decision:** No purchase-rate or selling-price field exists in any table (verified in
`supabase/migrations/001_initial_schema.sql`).

**Why:** Requirement explicitly prohibits displaying prices; the regulatory question of
whether purchase rates must be disclosed publicly (UP FSDA order dated 1 October 2026)
is unresolved — see docs/compliance-checklist.md. Storing prices would require a later
migration and client/Drug Inspector direction.

**Trade-offs:** If disclosure becomes mandatory, a new migration and admin UI for price
entry will be needed.

## ADR-005: Schema separation (public_info vs admin)

**Decision:** Two PostgreSQL schemas: `public_info` for publicly readable data and
`admin` for staff-only data.

**Why:** Enforces public/private separation at the database level, not only in application
code. RLS policies are easier to reason about when tables are grouped by access class.

**Alternatives considered:** Single `public` schema with column-level privileges — rejected
as more complex and harder to audit for this scope.

**Trade-offs:** Cross-schema foreign keys work normally in PostgreSQL; slight learning
curve for the client's future maintainers.

## ADR-006: No online ordering, cart, payments or delivery

**Decision:** Out of scope, per confirmed requirements.

**Why:** Avoids payment compliance (PCI/Digital Payments), medicine delivery regulation,
and order-state complexity. The site is information and stock display only.

## ADR-007: Supabase Auth with database-triggered profiles

**Decision:** Profiles table linked to `auth.users`; new users get a default `staff` role
via trigger; the first `owner` is promoted manually by SQL.

**Why:** No manually stored passwords; single source of identity. Manual owner seeding
avoids a self-registration escalation path.

**Trade-offs:** First owner setup is a manual SQL step the client must be walked through.
