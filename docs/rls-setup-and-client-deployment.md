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
| Read private stock records, contacts, documents | Yes |
| Read own profile (`admin.profiles`) | Yes |
| Read all profiles (`admin.profiles`) | No |
| Create stock records (`updated_by` auto-stamped to own auth ID) | Yes |
| Update stock records (`updated_by` auto-stamped to own auth ID) | Yes |
| Delete stock records | No |
| Read own import history (`imported_by = auth.uid()`) | Yes |
| Read other users' import history | No |
| Create own import history (`imported_by` auto-stamped to own auth ID) | Yes |
| Update own import history (`imported_by` preserved, not changed) | Yes |
| Update other users' import history | No |
| Delete import history | No |
| Change any user's role (including their own) | No |
| Modify owner accounts | No |
| Delete medicines | No |

Staff write policies use `current_user_role()` and `current_user_is_active()`
SECURITY DEFINER helpers. `updated_by` and `imported_by` are auto-stamped by
database triggers — callers cannot spoof another user's ID.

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

- Every role-checking policy includes `and public.current_user_is_active()`.
- When a user is deactivated (`is_active = false`), all RLS policies that
  reference their role immediately deny access.
- The signup trigger (`public.handle_new_user`) creates new profiles with
  `is_active = true` and `role = 'staff'`.

## 7. How role verification works (non-recursive)

Every write policy on protected tables checks the user's role through SECURITY
DEFINER helper functions instead of direct subqueries on `admin.profiles`:

```sql
public.current_user_role() = 'owner' and public.current_user_is_active()
```

The helper functions:

- **`public.current_user_role()`** — returns the authenticated user's role
  (`'owner'` or `'staff'`) by reading `admin.profiles` with `auth.uid()`.
- **`public.current_user_is_active()`** — returns true if the user's profile
  is active.

Both functions are `SECURITY DEFINER` with `set search_path = public, pg_temp`.
They bypass RLS on `admin.profiles` internally, so policies calling them do not
cause infinite recursion. Neither function accepts input parameters, so callers
cannot impersonate another user — `auth.uid()` is used internally.

`auth.uid()` is set by Supabase Auth and cannot be forged by the client.

## 8. How role escalation is prevented

- **No staff write policy on `admin.profiles`**: Staff has only SELECT on their
  own profile row (`auth.uid() = id`). Staff cannot INSERT, UPDATE, or DELETE
  any profile row — including their own.
- **Role changes require owner policy**: Only the `owner` role can modify
  `admin.profiles`, including changing the `role` column.
- **Auth metadata is never trusted**: `raw_user_meta_data` is used only for
  `full_name` display, never for role determination. The signup trigger
  hardcodes `role = 'staff'`.
- **SECURITY DEFINER functions**: `handle_new_user()` runs with table-owner
  privileges so it can create the profile row despite the new user having no
  RLS write privilege.

## 9. Auto-stamp audit fields

Two database triggers automatically stamp audit fields, preventing callers from
spoofing another user's identity:

| Trigger | Table | Fires on | Behavior |
|---|---|---|---|
| `stamp_updated_by` | `admin.stock_records` | BEFORE INSERT OR UPDATE | Sets `updated_by = auth.uid()` |
| `stamp_imported_by` | `admin.stock_import_history` | BEFORE INSERT OR UPDATE | Sets `imported_by = auth.uid()` on INSERT; explicitly preserves `old.imported_by` on UPDATE |

RLS policies still enforce that only active staff/owners can insert or update
these tables — the trigger only handles the audit field value.

## 10. Last-owner protection

A database trigger (`admin.protect_last_owner`) runs `BEFORE DELETE OR UPDATE`
on `admin.profiles`:

- **DELETE**: Returns `OLD` (allows deletion) if another active owner exists.
  Raises an exception if this is the last active owner.
- **UPDATE**: Returns `NEW` (allows update) if the operation doesn't remove
  the last active owner. Raises an exception if demoting or deactivating the
  last active owner.
- The count excludes the row being modified (`id <> old.id`), so deleting
  owner A when owner B is active is allowed.
- **Concurrency**: Uses `pg_advisory_xact_lock` to serialize concurrent
  owner-removal operations, preventing two simultaneous demotions from both
  observing a non-zero count and leaving zero active owners.

Recovery if the last owner is removed through direct SQL Editor access:

```sql
-- Promote any active staff user to owner:
update admin.profiles
set role = 'owner'
where id = '<staff-user-id>' and is_active;
```

## 11. How to apply the migration to a new client's Supabase project

1. Create a new Supabase project for the client (client provides their own
   email/account; this repository creates no accounts).
2. Open the Supabase SQL Editor for the client's project.
3. Copy the entire contents of `supabase/migrations/001_initial_schema.sql`.
4. Paste and run the migration as a single script.
5. Verify no errors in the SQL Editor output.
6. Add `public_info` and `admin` to the project's exposed API schemas
   (Dashboard → Project Settings → API → Exposed schemas).
7. Bootstrap the first owner (see section 12).
8. Configure `SUPABASE_URL` and `SUPABASE_ANON_KEY` in the client's frontend
   environment (Cloudflare Pages or other hosting).

## 12. Required Supabase dashboard configuration

- **Exposed API schemas**: Add both `public_info` and `admin`. Supabase's
  auto-generated REST/GraphQL API exposes only the `public` schema by default.
  Without this step, the frontend cannot query these tables.
- **RLS**: Enabled by the migration on all 9 tables. Verify in the Table
  Editor that RLS is ON for each table.
- **Auth**: Email/password or OTP sign-up enabled. The signup trigger
  automatically creates profile rows.

## 13. How to bootstrap the first owner securely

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

## 14. How to verify RLS policies

In the Supabase SQL Editor, run these checks:

```sql
-- Confirm RLS is enabled on all tables
select n.nspname as schemaname, c.relname as tablename, c.relrowsecurity as rowsecurity
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname in ('public_info','admin')
  and c.relkind = 'r'
order by n.nspname, c.relname;

-- Confirm each table has policies
select schemaname, tablename, policyname, cmd
from pg_policies
where schemaname in ('public_info','admin')
order by schemaname, tablename, cmd, policyname;

-- Confirm SECURITY DEFINER functions and owners
select n.nspname, p.proname, p.proowner::regrole as owner, p.prosecdef as security_definer
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public','admin')
  and p.proname in ('current_user_role','current_user_is_active',
                    'set_updated_at','stamp_updated_by','stamp_imported_by',
                    'protect_last_owner','handle_new_user')
order by n.nspname, p.proname;
```

## 15. Common setup errors and recovery steps

| Error | Cause | Recovery |
|---|---|---|
| "relation does not exist" on frontend | Custom schemas not exposed in Supabase API settings | Add `public_info` and `admin` to exposed API schemas |
| "permission denied for table" | Missing GRANT or RLS policy | Verify GRANTs and policies were applied |
| "cannot delete last active owner" | `protect_last_owner` trigger blocked the operation | Promote another user to owner first, then delete |
| Signup creates no profile row | Trigger not created or function error | Verify `on_auth_user_created` trigger and `handle_new_user` function |
| No owner exists after migration | First owner not promoted | Run the bootstrap SQL in section 13 |
| "permission denied for function" | Missing EXECUTE grant on SECURITY DEFINER helper | Grant execute to `authenticated` on helper functions |

**Last-owner lockout recovery:** If the last owner is deleted or deactivated
directly in SQL Editor (bypassing the trigger), recovery requires direct SQL
Editor access as the postgres/superuser role (see section 10).

## 16. Security limitations and manual steps

- **Last-owner protection is a trigger, not a constraint**: It can be bypassed
  by direct SQL Editor access as postgres/superuser. Documented recovery
  procedure exists (section 15).
- **First owner is manual**: There is no automated self-promotion path. The
  client must be walked through the bootstrap SQL.
- **Custom schema exposure is manual**: Must be configured in the Supabase
  dashboard for each client project.
- **No live database testing in this repository**: The migration and test script
  have been statically reviewed only. No PostgreSQL or Supabase execution has been
  performed in this environment. Live database validation must be performed against
  a disposable test database and again during client deployment.
- **Migration is one-time**: The migration is designed to be applied once to an
  empty Supabase project. Re-applying it will fail on `CREATE TABLE` (no
  `IF NOT EXISTS`) — triggers use `DROP TRIGGER IF EXISTS` for repeatable
  trigger creation only.

## 17. Validation script

`tests/rls-validation.sql` contains executable test cases for:
- Anonymous public SELECT / admin access denial / write denial
- Staff own profile access / role change denial / cross-user modification denial
- Owner profile management
- Staff medicine update/delete, owner medicine delete
- Staff stock record insert/update, auto-stamp of `updated_by`
- `updated_by` spoofing prevention
- Inactive account denial
- Last-owner protection and non-last-owner operations
- RLS recursion absence
- `imported_by` spoofing prevention
- Signup trigger creates staff profile
- Advisory lock in `protect_last_owner`

### Test prerequisites

1. A disposable local PostgreSQL/Supabase test database (not a client database)
2. The migration applied: `supabase/migrations/001_initial_schema.sql`
3. `psql` client installed
4. Run as `postgres`/superuser (the script creates a temporary table and a temporary helper function that it drops before exiting)

### Test commands

Run as postgres/superuser:

```bash
psql -d <test_database> -v ON_ERROR_STOP=on -f tests/rls-validation.sql
```

The script:
- Switches PostgreSQL roles with top-level `SET ROLE anon` / `SET ROLE authenticated` and `RESET ROLE`
- Sets Supabase JWT claims via JSON `request.jwt.claims` (plus legacy `request.jwt.claim.sub` and `request.jwt.claim.role`)
- Records results (`pass`, `fail`, `skip`) into a session-scoped temp table (`pg_temp.rls_test_results`) via `public._rls_test_assert()`, which is dropped before the script exits
- Prints `PASS:`, `SKIP:`, and `FAIL:` notices, then raises an exception in the final summary block if any test failed (causing a non-zero exit code under `ON_ERROR_STOP=on`)
- Does **not** treat arbitrary exceptions as passing security denials; negative tests check specific SQLSTATEs (`42501` or `P0001` with expected message) or exact affected row counts

### Actual executed test results

**No tests have been executed.** No local PostgreSQL/Supabase instance is
available in this environment. All test results are pending runtime execution.

### Tests still pending

All 25 test cases in `tests/rls-validation.sql` are untested at runtime:
1. `T01_anon_public_select` — Anonymous public `SELECT` on all 4 `public_info` tables
2. `T02_anon_admin_denied` — Anonymous `admin` access denied (`42501`)
3. `T03_anon_write_denied` — Anonymous write denied (`42501`)
4. `T04_staff_read_own_profile` — Active staff reads own profile only
5. `T05_staff_cannot_change_role` — Active staff cannot change own role
6. `T06_staff_cannot_modify_other_profile` — Active staff cannot modify another user's profile
7. `T07_owner_read_all_profiles` — Active owner sees all fixture profiles
8. `T08_staff_update_medicines` — Active staff can update medicines
9. `T09_staff_cannot_delete_medicines` — Active staff cannot delete medicines
10. `T10_owner_delete_medicines` — Active owner can delete medicines
11. `T11_staff_insert_stock_record` — Active staff inserts stock record; `updated_by` auto-stamped
12. `T12_staff_cannot_spoof_updated_by` — Active staff cannot spoof `updated_by`
13. `T13_inactive_staff_denied_write` — Inactive staff denied write (`42501`)
14. `T14_staff_import_history_own_and_preserve` — Staff inserts/updates own import history; `imported_by` preserved on update
15. `T15_staff_import_history_isolation` — Staff cannot read/update owner's import history; owner can update staff's row
16. `T16_owner_update_licence_document` — Owner can update `admin.licence_documents` (no missing `updated_at` crash)
17. `T17a_last_owner_delete_blocked` — Deleting last active owner blocked (1-owner state; skipped if pre-existing owners exist)
18. `T17b_last_owner_demote_blocked` — Demoting last active owner blocked (1-owner state; skipped if pre-existing owners exist)
19. `T17c_last_owner_deactivate_blocked` — Deactivating last active owner blocked (1-owner state; skipped if pre-existing owners exist)
20. `T18_non_last_owner_demote_allowed` — Demoting non-last owner succeeds (2-owner state)
21. `T19_non_last_owner_delete_allowed` — Deleting non-last owner succeeds (2-owner state)
22. `T20_no_rls_recursion` — No RLS recursion on `admin.profiles`
23. `T21_signup_trigger_creates_staff` — Fresh `auth.users` insert triggers active `staff` profile creation
24. `T22_trigger_functions_no_auth_execute` — Trigger-only functions deny `EXECUTE` to `anon`/`authenticated`; helper functions grant to `authenticated`
25. `T23_protect_last_owner_has_advisory_lock` — Static source check for `pg_advisory_xact_lock` (NOT a concurrency test)

### Live Supabase validation

**Not performed.** No live Supabase project exists. Live validation must be
performed against a disposable test database first, then during client deployment.

### Known limitations

- **Multi-session concurrency is not automated:** `T23` inspects function source
  text only. A manual two-session concurrency test procedure is documented at the
  bottom of `tests/rls-validation.sql` and must be executed manually against a
  disposable PostgreSQL database.
- The signup trigger test inserts directly into `auth.users`, which fires the
  actual `on_auth_user_created` trigger. This approximates Supabase Auth signup
  without running the full GoTrue/Auth service.
