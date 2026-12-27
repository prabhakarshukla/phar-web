# Architecture — Pharmacy Website

## 1. System architecture

```
Browser (static HTML/CSS/JS)
      |
      v
Cloudflare Pages (edge hosting, static assets)
      |
      v (anon key only; RLS enforced by Supabase)
Supabase (PostgreSQL + Auth + RLS)
      |
      v
Database schemas: public_info (public) | admin (staff-only)
```

- Frontend: vanilla HTML5/CSS3/JS, built with Vite, deployed as static files.
- No backend server; Supabase Edge Functions are out of scope for Phase 1.
- All client-to-Supabase traffic uses `SUPABASE_ANON_KEY`. The service-role key is never
  in frontend code.
- Tables live in custom schemas `public_info` and `admin`, NOT `public`. Supabase's
  auto-generated REST/GraphQL API exposes only the `public` schema by default. Before the
  frontend can access these tables, both schemas must be added to the project's exposed
  API schemas (Dashboard -> Project Settings -> API -> Exposed schemas, or via Supabase
  CLI config). This is a one-time manual project setting, not a migration.
- No online orders, cart, payments, or delivery.

## 2. Project structure

```
pharmacy-website/
├── .env.example
├── .gitignore
├── README.md
├── public/             # Reserved: public HTML pages (Phase 2)
├── admin/              # Reserved: admin HTML pages (Phase 2)
├── src/
│   ├── components/     # Reusable UI components (HTML partials / JS)
│   ├── css/            # Design tokens and component styles
│   ├── js/
│   │   └── modules/    # i18n, Supabase client, stock, auth utilities
│   └── assets/         # images, fonts, icons
├── supabase/
│   └── migrations/
│       └── 001_initial_schema.sql
├── tests/              # Placeholder for test suites
└── docs/
    ├── architecture.md
    ├── decisions.md
    ├── frontend.md
    ├── owner-stock-update-guide.md
    ├── compliance-checklist.md
    └── rls-setup-and-client-deployment.md
```

Filenames lowercase. No unnecessary abstraction or excessive folders.

## 3. Database design

### Schemas

- `public_info` — readable by the public website (pharmacy, licences, pharmacist,
  medicines).
- `admin` — staff-only (profiles, pharmacist contacts, licence documents, stock
  records, import history).

### Tables

| Schema | Table | Purpose | Public? |
|---|---|---|---|
| public_info | pharmacies | Pharmacy name, address, city, state, pincode, phone, email, opening hours, Google Maps place ID | Yes (read) |
| public_info | drug_licences | Licence number, type, issuing authority, issue/expiry dates, active flag | Yes (read) |
| public_info | pharmacist_profiles | Name, registration number, photo URL, qualification | Yes (read) |
| public_info | medicines | Name, salt, company, pack size, stock status, last stocked at | Yes (read) |
| admin | profiles | Auth user extension: full name, role (owner/staff), active flag | No |
| admin | pharmacist_contacts | Pharmacist phone/email (private) | No |
| admin | licence_documents | Scanned licence document URLs (private) | No |
| admin | stock_records | Quantity on hand, batch number, expiry date, updated by | No |
| admin | stock_import_history | Import file, row counts, status, error log | No |

### Keys and constraints

- Primary keys: `uuid`, default `gen_random_uuid()`, on every table.
- Foreign keys:
  - `drug_licences.pharmacy_id -> public_info.pharmacies.id` (cascade delete)
  - `pharmacist_profiles.pharmacy_id -> public_info.pharmacies.id` (cascade delete)
  - `profiles.id -> auth.users.id` (cascade delete)
  - `pharmacist_contacts.pharmacist_profile_id -> public_info.pharmacist_profiles.id`
  - `licence_documents.drug_licence_id -> public_info.drug_licences.id`
  - `stock_records.medicine_id -> public_info.medicines.id`
  - `stock_records.updated_by -> admin.profiles.id`
  - `stock_import_history.imported_by -> admin.profiles.id`
- Unique constraints:
  - `drug_licences (pharmacy_id, licence_number)`
  - `pharmacist_profiles (pharmacy_id, registration_number)`
  - `medicines (name, salt, company, pack_size)`
  - `pharmacist_contacts (pharmacist_profile_id)`
- Data types: `text`, `date`, `timestamptz`, `jsonb` (opening hours), `integer` (quantity),
  `boolean` (is_active).
- Timestamps: `created_at` and `updated_at` (`timestamptz`, default `now()`) on
  `public_info.pharmacies`, `public_info.drug_licences`, `public_info.pharmacist_profiles`,
  `public_info.medicines`, `admin.profiles`, and `admin.pharmacist_contacts`.
  Exceptions: `admin.stock_records` has `updated_at` only (no `created_at`);
  `admin.licence_documents` has `uploaded_at` only (no `updated_at`);
  `admin.stock_import_history` has `created_at` and `completed_at` (no `updated_at`).
  The shared `admin.set_updated_at()` trigger is attached only to the 7 tables that
  actually contain an `updated_at` column.
- `stock_status` values consistent everywhere: `in_stock`, `low_stock`, `out_of_stock`
  (enforced by CHECK constraint).
- `stock_records.quantity_on_hand` integer `>= 0` (CHECK constraint).
- No purchase-rate or selling-price field in any table.
- `profiles.role` CHECK: `owner` or `staff`.

### Security-definer functions

| Function | Purpose | Security |
|---|---|---|
| `public.current_user_role()` | Returns authenticated user's role (`owner`/`staff`) | SECURITY DEFINER, explicit `search_path`, no input params |
| `public.current_user_is_active()` | Returns true if user's profile is active | SECURITY DEFINER, explicit `search_path`, no input params |
| `admin.set_updated_at()` | Maintains `updated_at` on all tables | SECURITY DEFINER, explicit `search_path` |
| `admin.stamp_updated_by()` | Auto-stamps `updated_by = auth.uid()` on stock_records | SECURITY DEFINER, explicit `search_path` |
| `admin.stamp_imported_by()` | Auto-stamps `imported_by = auth.uid()` on stock_import_history | SECURITY DEFINER, explicit `search_path` |
| `admin.protect_last_owner()` | Prevents deleting/demoting the last active owner | SECURITY DEFINER, explicit `search_path` |
| `public.handle_new_user()` | Auto-creates profile on Auth signup | SECURITY DEFINER, explicit `search_path`, hardcodes `role = 'staff'` |

All security-definer functions use `set search_path = public, pg_temp` to prevent
search_path injection attacks. None accept input parameters, so callers cannot
impersonate another user — `auth.uid()` is used internally.

`EXECUTE` is revoked from `PUBLIC` on all seven functions. Only the two RLS helper
functions (`public.current_user_role()` and `public.current_user_is_active()`) grant
`EXECUTE` to `authenticated`. The five trigger-only functions revoke `EXECUTE` from
`public`, `anon`, and `authenticated` because PostgreSQL invokes them via their
triggers, not direct client calls.

### Base table privileges

RLS restricts rows; GRANTs enable base table access:

- `anon`: `USAGE` on `public_info`; `SELECT` on all `public_info` tables. No access to
  `admin` schema (defense in depth).
- `authenticated`: `USAGE` on both schemas; `SELECT` on all tables;
  `INSERT/UPDATE/DELETE` on all `public_info` and `admin` tables. RLS policies then
  restrict which rows each authenticated user can touch.

Without these grants, RLS policies are unreachable because the role lacks the base
privilege. The migration includes them; do not remove them.

### Auto-stamp triggers

| Trigger | Table | Fires on | Behavior |
|---|---|---|---|
| `stamp_updated_by` | `admin.stock_records` | BEFORE INSERT OR UPDATE | Sets `updated_by = auth.uid()` |
| `stamp_imported_by` | `admin.stock_import_history` | BEFORE INSERT OR UPDATE | Sets `imported_by = auth.uid()` on INSERT only; preserves original on UPDATE |

These triggers prevent callers from spoofing another user's ID. RLS policies still
enforce that only active staff/owners can insert or update these tables.

### Indexes

- Primary key indexes (automatic).
- Unique constraint indexes (automatic).
- No explicit secondary index is created in `001_initial_schema.sql` (including no
  explicit index on `public_info.medicines.updated_at`). Role filtering in policies uses
  `auth.uid()` against `admin.profiles.id` (primary key), evaluated via SECURITY DEFINER
  helpers. Add an explicit index on `medicines(updated_at)` or FK columns later if query
  plans justify it as catalog size grows.

### RLS policies

Each table has policies split by command type (SELECT / INSERT / UPDATE / DELETE).
No `WITH CHECK` on DELETE policies (PostgreSQL does not support it). Policies on the
same table are ORed together by PostgreSQL.

Profile-role checks use SECURITY DEFINER helpers (`public.current_user_role()`,
`public.current_user_is_active()`) instead of direct subqueries on `admin.profiles`,
eliminating RLS recursion. PostgreSQL does NOT automatically bypass RLS for ordinary
subqueries — the helpers are required.

- **`public_info` tables**: Public SELECT for `anon, authenticated using (true)`.
  Owner-only INSERT/UPDATE/DELETE.
  Medicines: staff+owner INSERT/UPDATE; owner-only DELETE.
- **`admin.profiles`**: Staff SELECT own row only (`auth.uid() = id`); owners
  SELECT/INSERT/UPDATE/DELETE all. No staff write policy — staff cannot change their
  own or another user's role.
- **`admin.stock_records`**: Staff+owner SELECT/INSERT/UPDATE; owner-only DELETE.
  `updated_by` auto-stamped by trigger (not set via `with check`).
- **`admin.stock_import_history`**: Staff SELECT/INSERT/UPDATE own rows only
  (`imported_by = auth.uid()`); owners SELECT/INSERT/UPDATE/DELETE all rows.
  `imported_by` auto-stamped on INSERT and preserved (`old.imported_by`) on UPDATE.
- **`admin.pharmacist_contacts` and `admin.licence_documents`**: Staff+owner SELECT;
  owner-only write.

### Weekly stock updates and last-updated date

- Staff/owners upload an Excel/CSV file through the admin import UI (preview + validation).
- Each import writes a row to `admin.stock_import_history` (status pending → completed/
  failed/partial, row counts, error log).
- On successful import, `public_info.medicines` rows are updated/inserted
  (`stock_status`, `last_stocked_at`, `updated_at`), and `admin.stock_records` holds
  quantity/batch/expiry.
- The public "last updated" date is derived as `max(updated_at)` across
  `public_info.medicines`, shown on the public site.
- Expected cadence: weekly, per the owner-stock-update guide.

## 4. Public / private data separation

Public (`public_info`, selectable by anonymous users):
- Pharmacy identity, address, contact, opening hours, Google Maps place ID
- Drug licence number, type, issuing authority, validity dates
- Pharmacist name, registration number, photograph URL, qualification
- Medicine name, salt, company, pack size, stock status, last stocked at

Private (`admin`, no anonymous access):
- Auth user profiles, roles, active status
- Pharmacist phone/email
- Licence document URLs
- Stock quantity, batch number, expiry date
- Import history, error logs

A public view exposing only approved medicine fields can be added in Phase 2; no such view
is required by the schema above because the `medicines` table contains only approved public
fields already.

## 5. Authentication and authorization

- Authentication: Supabase Auth (email/password or OTP per project config). No manually
  stored passwords.
- On signup, a database trigger (`public.handle_new_user`) creates a row in
  `admin.profiles` with default role `staff`.
- Authorization: enforced by Row Level Security, not by client-side checks.
- Roles:
  - `owner`: manages pharmacy info, licences, pharmacist profiles, medicines, stock,
    staff accounts, import history, licence documents, pharmacist contacts.
  - `staff`: creates/reads/updates medicines and stock records; creates/reads/updates own
    import-history rows (`imported_by = auth.uid()`); reads profiles (own row), contacts,
    documents, and stock records. Staff cannot delete medicines, delete stock records,
    read/update other users' import-history rows, manage staff accounts, or manage licence
    documents/contacts.
  - `anonymous` / public: read-only on `public_info` tables; no write access to any table;
    no access to `admin` schema.

### First-owner bootstrap (run once, manually)

After the migration runs there is NO owner — every new signup gets role `staff` via the
trigger. Promote the first owner as follows (in the Supabase SQL Editor):

```sql
-- 1. Find the intended owner's auth ID after they sign up:
select id, email from auth.users where email = 'owner@example.com';

-- 2. Promote that user to owner:
update admin.profiles set role = 'owner' where id = '<auth-user-id-from-step-1>';

-- 3. Verify:
select id, full_name, role, is_active from admin.profiles;
```

Until this is done, no one can manage pharmacy info, staff accounts, or delete records.
Do not delete the last owner profile; recovery requires direct SQL Editor access as the
postgres/superuser role.

### Permission matrices

#### Owner vs Staff

| Action | Owner | Staff | Anonymous |
|---|---|---|---|
| Read public pharmacy/licence/pharmacist/medicines | Yes | Yes | Yes |
| Read private stock/contacts/docs | Yes | Yes (read) | No |
| Read own profile | Yes | Yes (own) | No |
| Read all profiles | Yes | No | No |
| Read own import history | Yes | Yes (own) | No |
| Read all import history | Yes | No | No |
| Create/update medicines | Yes | Yes | No |
| Delete medicines | Yes | No | No |
| Create/update any stock record | Yes | Yes | No |
| Delete stock records | Yes | No | No |
| `updated_by` stamped to current user on stock update | Yes | Yes | N/A |
| Create import history | Yes | Yes (own) | No |
| Update own import history | Yes | Yes (own) | No |
| Update/delete any import history | Yes | No | No |
| Manage staff accounts (profiles) | Yes | No | No |
| Manage pharmacist contacts / licence documents | Yes | No | No |

#### Anonymous access (per table)

| Schema | Table | SELECT | INSERT | UPDATE | DELETE |
|---|---|---|---|---|---|
| public_info | pharmacies | Yes | No | No | No |
| public_info | drug_licences | Yes | No | No | No |
| public_info | pharmacist_profiles | Yes | No | No | No |
| public_info | medicines | Yes | No | No | No |
| admin | profiles | No | No | No | No |
| admin | pharmacist_contacts | No | No | No | No |
| admin | licence_documents | No | No | No | No |
| admin | stock_records | No | No | No | No |
| admin | stock_import_history | No | No | No | No |

Anonymous users have no table privileges in the `admin` schema (no `USAGE` grant), so
they cannot access private tables even before RLS is evaluated.

**Staff restrictions on `admin.profiles`:** Staff has no INSERT/UPDATE/DELETE policy on
`admin.profiles` — only SELECT on their own row. Staff cannot change their own role,
change another user's role, modify owner accounts, or access owner-only settings. All
profile mutations require the `owner` role.

**Single-pharmacy boundary:** This schema is designed for a single independent pharmacy
per Supabase project. All data is implicitly scoped to one pharmacy — there is one row in
`public_info.pharmacies`, and all medicines, stock records, and imports belong to that
pharmacy. No `pharmacy_id` column is needed on `profiles`, `stock_records`, or
`stock_import_history` because there is no multi-branch or multi-pharmacy support.

**Reusable per-client architecture:** Each pharmacy client gets their own Supabase project
with their own database and credentials. The same migration file
(`supabase/migrations/001_initial_schema.sql`) is applied to each client's project. The
frontend code (Vite + Vanilla JS) is shared as a template; only environment variables
(`SUPABASE_URL`, `SUPABASE_ANON_KEY`) and client-specific data differ per deployment.

**Last-owner protection:** A database trigger (`admin.protect_last_owner`) prevents
deleting or demoting/deactivating the last active owner profile. If this happens through
direct SQL Editor access (bypassing the trigger), recovery requires direct SQL Editor
access as the postgres/superuser role:

```sql
-- Recover by promoting any active staff user to owner:
update admin.profiles
set role = 'owner'
where id = '<staff-user-id>' and is_active;
```

Documented recovery: never delete the last owner profile; always ensure at least one
active owner exists before demoting or removing any owner account.

## 6. Stock update workflow (outline)

1. Owner/staff signs in through Supabase Auth.
2. Opens admin stock import page, uploads Excel/CSV.
3. Client-side preview + validation (columns, required fields, date formats, status values).
4. On confirm: rows written to `admin.stock_records`; `public_info.medicines` updated;
   `admin.stock_import_history` row created with status and counts.
5. Public site reflects new `stock_status` values; `max(medicines.updated_at)` shown as
   last-updated date.
