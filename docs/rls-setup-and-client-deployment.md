# RLS Setup and Client Deployment — Pharmacy Website

Reusable Row Level Security (RLS) architecture for the pharmacy website template.
One Supabase project per pharmacy client. This document applies to every client
deployment.

## 1. Why RLS is required

Row Level Security (RLS) is PostgreSQL's built-in row-level access control. It
is the enforcement boundary for the pharmacy website because:

- The frontend is a static site (Vite + Vanilla JS) with no backend server.
- The frontend connects directly to Supabase using `SUPABASE_ANON_KEY`.
- There is no application-layer middleware to enforce access rules.
- RLS policies are evaluated by the database on every query, so they cannot be
  bypassed by client-side code.

Without RLS, any user with the anon key could read or modify all pharmacy data,
including private stock quantities, staff contact details, and licence documents.

## 2. Public vs private tables

The schema uses two PostgreSQL schemas:

### `public_info` — publicly readable

| Table | Contents | Anonymous access |
|---|---|---|
| `pharmacies` | Pharmacy name, address, city, state, pincode, phone, email, opening hours, Google Maps place ID | SELECT only |
| `drug_licences` | Licence number, type, issuing authority, issue/expiry dates, active flag | SELECT only |
| `pharmacist_profiles` | Pharmacist name, registration number, photo URL, qualification | SELECT only |
| `medicines` | Medicine name, salt, company, pack size, stock status, last stocked at | SELECT only |

No purchase-rate or selling-price field exists in any table.

### `admin` — staff-only (no anonymous access)

| Table | Contents | Anonymous access |
|---|---|---|
| `profiles` | Auth user ID, full name, role (owner/staff), active flag | None |
| `pharmacist_contacts` | Pharmacist phone, email | None |
| `licence_documents` | Scanned licence document URLs | None |
| `stock_records` | Quantity on hand, batch number, expiry date, updated by | None |
| `stock_import_history` | Import file name, row counts, status, error log | None |

Anonymous users have no `USAGE` privilege on the `admin` schema, so they cannot
access these tables even before RLS is evaluated.

## 3. Anonymous access rules

- **SELECT** on all `public_info` tables (pharmacies, drug licences, pharmacist profiles, medicines).
- **No INSERT/UPDATE/DELETE** on any table.
- **No access** to the `admin` schema (no `USAGE` grant).
- Policies: `for select to anon, authenticated using (true)` on each `public_info` table.

## 4. Staff permissions

Staff members (role = `staff`, is_active = true) can:

| Action | Allowed? |
|---|---|
| Read public pharmacy/licence/pharmacist/medicine data | Yes |
| Read private profiles, stock records, import history, contacts, documents | Yes |
| Create stock records (`updated_by` = own auth ID) | Yes |
| Update stock records (`updated_by` = own auth ID) | Yes |
| Delete stock records | No |
| Create import history (`imported_by` = own auth ID) | Yes |
| Update own import history rows | Yes |
| Delete import history | No |
| Change any user's role (including their own) | No |
| Modify owner accounts | No |
| Delete medicines | No |

Staff write policies use `with check` to stamp `updated_by = auth.uid()` or
`imported_by = auth.uid()`, ensuring every change is attributed to the user who
made it.

## 5. Owner permissions

Owners (role = `owner`, is_active = true) can:

| Action | Allowed? |
|---|---|
| Read all public and private data | Yes |
| Create/update/delete pharmacy information | Yes |
| Create/update/delete drug licences | Yes |
| Create/update/delete pharmacist profiles | Yes |
| Create/update/delete medicines (including delete) | Yes |
| Create/update/delete stock records (any record) | Yes |
| Create/update/delete import history (any row) | Yes |
| Create/update/delete pharmacist contacts | Yes |
| Create/update/delete licence documents | Yes |
| Create/update/delete staff profiles (including role changes) | Yes |
| Delete/deactivate another owner | Only if another active owner exists |

## 6. Inactive account restrictions

- Every role-checking policy includes `and is_active` on the profile row.
- When a user is deactivated (`is_active = false`), all RLS policies that
  reference their role immediately deny access.
- The signup trigger (`public.handle_new_user`) creates new profiles with
  `is_active = true` and `role = 'staff'`.

## 7. How role verification works

Every write policy on protected tables checks `admin.profiles` using
`auth.uid()` (the authenticated user's ID from Supabase Auth):

```sql
exists (
    select 1 from admin.profiles
    where id = auth.uid() and role = 'owner' and is_active
)
```

- `auth.uid()` is set by Supabase Auth and cannot be forged by the client.
- The `is_active` check ensures deactivated users lose access immediately.
- The `role` check enforces owner-only vs staff+owner operations.

Client-side role checks (in JavaScript) are supplementary only — RLS is the
enforcement boundary.

## 8. How role escalation is prevented

- **No staff write policy on `admin.profiles`**: Staff has only SELECT on their
  own profile row. Staff cannot INSERT, UPDATE, or DELETE any profile row.
- **Role changes require owner policy**: Only the `owner` role can modify
  `admin.profiles`, including changing the `role` column.
- **Auth metadata is never trusted**: `raw_user_meta_data` is used only for
  `full_name` display, never for role determination. The signup trigger
  hardcodes `role = 'staff'`.
- **SECURITY DEFINER functions**: `handle_new_user()` runs with table-owner
  privileges so it can create the profile row despite the new user having no
  RLS write privilege.

## 9. How to apply the migration to a new client's Supabase project

1. Create a new Supabase project for the client (client provides their own
   email/account; this repository creates no accounts).
2. Open the Supabase SQL Editor for the client's project.
3. Copy the entire contents of `supabase/migrations/001_initial_schema.sql`.
4. Paste and run the migration as a single script.
5. Verify no errors in the SQL Editor output.
6. Add `public_info` and `admin` to the project's exposed API schemas
   (Dashboard → Project Settings → API → Exposed schemas).
7. Bootstrap the first owner (see section 11).
8. Configure `SUPABASE_URL` and `SUPABASE_ANON_KEY` in the client's frontend
   environment (Cloudflare Pages or other hosting).

## 10. Required Supabase dashboard configuration

- **Exposed API schemas**: Add both `public_info` and `admin`. Supabase's
  auto-generated REST/GraphQL API exposes only the `public` schema by default.
  Without this step, the frontend cannot query these tables.
- **RLS**: Enabled by the migration on all 9 tables. Verify in the Table
  Editor that RLS is ON for each table.
- **Auth**: Email/password or OTP sign-up enabled. The signup trigger
  automatically creates profile rows.

## 11. How to bootstrap the first owner securely

After the migration runs, every new signup gets role `staff` by default. There
is no owner until one is manually promoted:

```sql
-- 1. Have the intended owner sign up through the website/Supabase Auth.
--    This creates an auth.users row and (via the trigger) a staff profile.

-- 2. Find the new user's auth ID:
select id, email from auth.users where email = 'owner@example.com';

-- 3. Promote that user to owner:
update admin.profiles
set role = 'owner'
where id = '<auth-user-id-from-step-2>';

-- 4. Verify:
select id, full_name, role, is_active from admin.profiles;
```

Until step 3 is completed, no owner exists, so no one can manage pharmacy
information, staff accounts, or delete records.

## 12. How to verify RLS policies

In the Supabase SQL Editor, run these checks:

```sql
-- Confirm RLS is enabled on all tables
select schemaname, tablename, rowsecurity
from pg_tables
join pg_class on pg_class.relname = tablename
where schemaname in ('public_info','admin');

-- Confirm anon has no admin schema access
-- (Attempting to query admin tables as anon should fail)

-- Confirm each table has policies
select schemaname, tablename, policyname, cmd
from pg_policies
where schemaname in ('public_info','admin')
order by schemaname, tablename, cmd;
```

## 13. Common setup errors and recovery steps

| Error | Cause | Recovery |
|---|---|---|
| "relation does not exist" on frontend | Custom schemas not exposed in Supabase API settings | Add `public_info` and `admin` to exposed API schemas |
| "permission denied for table" | Missing GRANT or RLS policy | Verify GRANTs and policies were applied |
| "cannot delete last active owner" | `protect_last_owner` trigger blocked the operation | Promote another user to owner first, then delete |
| Signup creates no profile row | Trigger not created or function error | Verify `on_auth_user_created` trigger and `handle_new_user` function |
| No owner exists after migration | First owner not promoted | Run the bootstrap SQL in section 11 |

**Last-owner lockout recovery:** If the last owner is deleted or deactivated
directly in SQL Editor (bypassing the trigger), recovery requires direct SQL
Editor access as the postgres/superuser role:

```sql
-- Promote any active staff user to owner:
update admin.profiles
set role = 'owner'
where id = '<staff-user-id>' and is_active;
```

## 14. Security limitations and manual steps

- **Last-owner protection is a trigger, not a constraint**: It can be bypassed
  by direct SQL Editor access as postgres/superuser. Documented recovery
  procedure exists (section 13).
- **First owner is manual**: There is no automated self-promotion path. The
  client must be walked through the bootstrap SQL.
- **Custom schema exposure is manual**: Must be configured in the Supabase
  dashboard for each client project.
- **No live database testing in this repository**: The migration is validated
  by static SQL audit only. Live Supabase validation must be performed by the
  client during their deployment.
- **RLS recursion on admin.profiles**: Policies on `admin.profiles` reference
  the same table in subqueries. PostgreSQL evaluates such subqueries without
  RLS (using table-owner privileges), so there is no infinite recursion. This
  is documented PostgreSQL behavior.
