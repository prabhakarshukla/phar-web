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
    ├── owner-stock-update-guide.md
    └── compliance-checklist.md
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
- Timestamps: `created_at` and `updated_at` (`timestamptz`, default `now()`) on every table;
  `updated_at` maintained by a shared trigger function (`admin.set_updated_at`).
- `stock_status` values consistent everywhere: `in_stock`, `low_stock`, `out_of_stock`
  (enforced by CHECK constraint).
- `stock_records.quantity_on_hand` integer `>= 0` (CHECK constraint).
- No purchase-rate or selling-price field in any table.
- `profiles.role` CHECK: `owner` or `staff`.

### Indexes

- Primary key indexes (automatic).
- Unique constraint indexes (automatic).
- Foreign key columns used in RLS subqueries (`admin.profiles.id`, `admin.profiles.role`) —
  `id` is the primary key; role filtering scans profiles by `auth.uid()`, which is the
  authenticated user's own row — no additional index required at this scale.
- `medicines.updated_at` supports the public "last updated" display.

### Base table privileges

RLS restricts rows but does not grant base table privileges. The migration grants:

- `anon`: `USAGE` on `public_info`; `SELECT` on all `public_info` tables. No access to
  `admin` schema or tables (defense in depth).
- `authenticated`: `USAGE` on both schemas; `SELECT` on all tables; `INSERT/UPDATE/DELETE`
  on `admin` tables. RLS policies then restrict which rows each authenticated user can
  touch.

Without these grants, RLS policies are unreachable because the role lacks the base
privilege. The migration includes them; do not remove them.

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
    import rows; reads profiles, contacts, documents, stock, import history. Staff cannot
    delete medicines, delete stock records, manage staff accounts, or manage licence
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
| Read private profiles/stock/imports/contacts/docs | Yes | Yes (read) | No |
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

**Single-pharmacy boundary:** This schema is designed for a single independent pharmacy.
All data is implicitly scoped to one pharmacy — there is one row in
`public_info.pharmacies`, and all medicines, stock records, and imports belong to that
pharmacy. No `pharmacy_id` column is needed on `profiles`, `stock_records`, or
`stock_import_history` because there is no multi-branch or multi-pharmacy support in
Phase 1. If multi-branch support is needed later, a `pharmacy_id` foreign key should be
added to `profiles`, `stock_records`, and `stock_import_history`, with RLS policies
scoped to the user's pharmacy.

**Last-owner protection:** RLS does not prevent an owner from deleting or demoting the
last remaining owner profile. If this happens, no one can manage pharmacy info, staff
accounts, or delete records. Recovery requires direct access to the Supabase SQL Editor
as the postgres/superuser role:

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
