-- Phase 3.1 RLS Validation Tests — Pharmacy Website
--
-- These tests are designed to be run against a disposable local PostgreSQL/
-- Supabase database. They are NOT run against a client database.
-- Each test section can be executed independently.
--
-- Prerequisites:
--   1. The migration (supabase/migrations/001_initial_schema.sql) has been applied.
--   2. Test users exist in auth.users with profiles in admin.profiles.
--
-- Usage:
--   Run each section as the relevant database role (anon, authenticated user X, etc.)
--   or use SECURITY DEFINER wrappers to simulate role context.
--
-- Results:
--   PASS = expected behavior observed
--   FAIL = unexpected behavior (investigate immediately)

-- ============================================
-- Test helpers (run as postgres/superuser)
-- ============================================

-- Create test users in auth.users (requires postgres/superuser or direct DB access)
-- Insert test profiles directly (bypassing RLS for setup)

-- ============================================
-- Test 1: Anonymous public SELECT
-- Expected: PASS (anon can read public_info tables)
-- ============================================

-- Run as anon:
-- select count(*) from public_info.pharmacies;          -- should succeed
-- select count(*) from public_info.drug_licences;       -- should succeed
-- select count(*) from public_info.pharmacist_profiles; -- should succeed
-- select count(*) from public_info.medicines;           -- should succeed

-- ============================================
-- Test 2: Anonymous admin access denial
-- Expected: FAIL (anon has no USAGE on admin schema)
-- ============================================

-- Run as anon:
-- select count(*) from admin.profiles;                  -- should fail: permission denied
-- select count(*) from admin.stock_records;             -- should fail

-- ============================================
-- Test 3: Anonymous write denial
-- Expected: FAIL on all tables
-- ============================================

-- Run as anon:
-- insert into public_info.medicines (...) values (...); -- should fail: no INSERT policy
-- update public_info.medicines set stock_status = 'in_stock' where id = ...; -- should fail
-- delete from public_info.medicines where id = ...;     -- should fail

-- ============================================
-- Test 4: Staff own profile access
-- Expected: PASS (staff can SELECT own profile)
-- ============================================

-- Run as authenticated staff user (auth.uid() = staff_profile.id):
-- select id, full_name, role from admin.profiles where id = auth.uid();  -- should succeed

-- ============================================
-- Test 5: Staff cannot change role
-- Expected: FAIL (no staff write policy on admin.profiles)
-- ============================================

-- Run as authenticated staff user:
-- update admin.profiles set role = 'owner' where id = auth.uid();  -- should fail

-- ============================================
-- Test 6: Staff cannot modify another user's profile
-- Expected: FAIL
-- ============================================

-- Run as authenticated staff user (auth.uid() != other_user_id):
-- update admin.profiles set full_name = 'Hacked' where id = 'other-user-id';  -- should fail
-- delete from admin.profiles where id = 'other-user-id';                       -- should fail

-- ============================================
-- Test 7: Owner can manage staff profiles
-- Expected: PASS (owner can SELECT/INSERT/UPDATE/DELETE all profiles)
-- ============================================

-- Run as authenticated owner user:
-- select id, full_name, role from admin.profiles;                           -- should succeed
-- update admin.profiles set role = 'staff' where id = 'staff-user-id';      -- should succeed
-- insert into admin.profiles (id, full_name, role, is_active)
--   values ('new-user-id', 'New User', 'staff', true);                       -- should succeed

-- ============================================
-- Test 8: Staff can update permitted medicines
-- Expected: PASS
-- ============================================

-- Run as authenticated staff user:
-- update public_info.medicines set stock_status = 'low_stock' where id = 'medicine-id';  -- should succeed

-- ============================================
-- Test 9: Staff cannot delete medicines
-- Expected: FAIL
-- ============================================

-- Run as authenticated staff user:
-- delete from public_info.medicines where id = 'medicine-id';  -- should fail

-- ============================================
-- Test 10: Owner can delete medicines
-- Expected: PASS
-- ============================================

-- Run as authenticated owner user:
-- delete from public_info.medicines where id = 'medicine-id';  -- should succeed

-- ============================================
-- Test 11: Staff can insert/update their own stock records
-- Expected: PASS
-- ============================================

-- Run as authenticated staff user:
-- insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date, updated_by)
--   values ('medicine-id', 10, 'BATCH-001', '2027-12-31', auth.uid());  -- should succeed
-- update admin.stock_records set quantity_on_hand = 5 where id = 'stock-record-id';  -- should succeed

-- ============================================
-- Test 12: updated_by is automatically stamped
-- Expected: PASS (updated_by = auth.uid() after insert/update)
-- ============================================

-- Run as authenticated staff user:
-- insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
--   values ('medicine-id', 10, 'BATCH-001', '2027-12-31');  -- updated_by should = auth.uid()
-- select updated_by from admin.stock_records where id = last_insert_id();  -- should = auth.uid()

-- ============================================
-- Test 13: Staff cannot spoof updated_by
-- Expected: FAIL or corrected (trigger overwrites with auth.uid())
-- ============================================

-- Run as authenticated staff user (auth.uid() != 'other-user-id'):
-- insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date, updated_by)
--   values ('medicine-id', 10, 'BATCH-001', '2027-12-31', 'other-user-id');  -- trigger sets updated_by = auth.uid(), not 'other-user-id'
-- select updated_by from admin.stock_records where id = last_insert_id();  -- should = auth.uid(), NOT 'other-user-id'

-- ============================================
-- Test 14: Inactive accounts are denied
-- Expected: FAIL (is_active = false user cannot write)
-- ============================================

-- Run as authenticated user with is_active = false:
-- insert into admin.stock_records (...) values (...);  -- should fail
-- update public_info.medicines set stock_status = 'in_stock' where id = '...';  -- should fail

-- ============================================
-- Test 15: Last-owner protection works
-- Expected: FAIL (cannot delete/demote/deactivate last active owner)
-- ============================================

-- Run as authenticated owner user (only active owner):
-- delete from admin.profiles where id = auth.uid();           -- should fail (exception)
-- update admin.profiles set role = 'staff' where id = auth.uid();  -- should fail (exception)
-- update admin.profiles set is_active = false where id = auth.uid();  -- should fail (exception)

-- ============================================
-- Test 16: Non-last-owner deletion works
-- Expected: PASS (when >= 2 active owners exist)
-- ============================================

-- Run as authenticated owner user A (owner B also active):
-- delete from admin.profiles where id = 'owner-B-id';  -- should succeed

-- ============================================
-- Test 17: Demoting one owner when another active owner exists
-- Expected: PASS
-- ============================================

-- Run as authenticated owner user A (owner B also active):
-- update admin.profiles set role = 'staff' where id = 'owner-B-id';  -- should succeed

-- ============================================
-- Test 18: No RLS recursion
-- Expected: PASS (policies resolve without infinite recursion)
-- ============================================

-- Run as authenticated owner user:
-- select * from admin.profiles where id = auth.uid();  -- should resolve quickly, no stack overflow
-- select * from admin.profiles;  -- owner can read all, should resolve

-- ============================================
-- Test 19: Staff cannot modify imported_by on existing import records
-- Expected: FAIL or preserved (trigger preserves imported_by on UPDATE)
-- ============================================

-- Run as authenticated staff user:
-- update admin.stock_import_history set imported_by = 'other-user-id' where id = 'import-id';  -- trigger preserves original imported_by
-- select imported_by from admin.stock_import_history where id = 'import-id';  -- should = original value, not 'other-user-id'

-- ============================================
-- End of test script
-- ============================================
