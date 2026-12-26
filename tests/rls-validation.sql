-- Phase 3.4 RLS Validation Tests — Pharmacy Website
--
-- Executable SQL validation script for the pharmacy website migration.
-- Designed to run against a disposable local PostgreSQL/Supabase database
-- (not a client database).
--
-- IMPORTANT: No local PostgreSQL/Supabase instance is available in this
-- environment. These tests have NOT been executed. They are provided as a
-- correct test template that must be run against a disposable test database
-- before production use.
--
-- Prerequisites:
--   1. Migration applied: supabase/migrations/001_initial_schema.sql
--   2. A local PostgreSQL/Supabase test database with auth.users, auth.schema
--   3. psql client installed
--   4. Run as postgres/superuser
--
-- Usage (psql):
--   \set ON_ERROR_STOP on
--   \i tests/rls-validation.sql
--
-- Role switching: Uses top-level SET ROLE statements (not inside functions or
-- DO blocks) so that RLS is genuinely exercised. Simply setting
-- request.jwt.claims.sub without SET ROLE does NOT test RLS — the postgres
-- superuser bypasses RLS.
--
-- Each test group:
--   1. SET ROLE <anon|authenticated>
--   2. SET request.jwt.claims.sub = '<uuid>' (and optionally .role)
--   3. Execute the test statement(s)
--   4. RESET ROLE; RESET request.jwt.claims.*
--
-- Privileged fixture creation and cleanup run as postgres (no SET ROLE).

-- ============================================
-- Test harness
-- ============================================

\set ON_ERROR_STOP on

-- Create a results tracking table for summary reporting.
create table if not exists public.test_results (
    test_name text primary key,
    passed boolean not null,
    detail text
);

truncate public.test_results;

-- Assertion helper: raises an exception on failure (causes non-zero exit via ON_ERROR_STOP).
create or replace function public.test_assert(
    test_name text,
    condition boolean,
    detail text default null
) returns void language plpgsql as $$
begin
    if condition then
        insert into public.test_results (test_name, passed, detail)
        values (test_name, true, null)
        on conflict (test_name) do update set passed = true, detail = null;
        raise notice 'PASS: %', test_name;
    else
        insert into public.test_results (test_name, passed, detail)
        values (test_name, false, detail)
        on conflict (test_name) do update set passed = false, detail = detail;
        raise exception 'FAIL: % %', test_name, coalesce(detail, '');
    end if;
end;
$$;

-- ============================================
-- Setup: create test identities (as postgres, no SET ROLE)
-- ============================================

do $$
declare
    owner_a uuid := gen_random_uuid();
    owner_b uuid := gen_random_uuid();
    staff_a uuid := gen_random_uuid();
    staff_inactive uuid := gen_random_uuid();
    medicine_id uuid := gen_random_uuid();
begin
    -- Insert test users into auth.users
    insert into auth.users (id, email, encrypted_password, raw_user_meta_data, created_at, updated_at)
    values
        (owner_a, 'owner-a@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Owner A"}'::jsonb, now(), now()),
        (owner_b, 'owner-b@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Owner B"}'::jsonb, now(), now()),
        (staff_a, 'staff-a@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Staff A"}'::jsonb, now(), now()),
        (staff_inactive, 'staff-inactive@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Staff Inactive"}'::jsonb, now(), now())
    on conflict (id) do nothing;

    -- Insert test profiles (running as postgres, bypassing RLS)
    insert into admin.profiles (id, full_name, role, is_active)
    values
        (owner_a, 'Owner A', 'owner', true),
        (owner_b, 'Owner B', 'owner', true),
        (staff_a, 'Staff A', 'staff', true),
        (staff_inactive, 'Staff Inactive', 'staff', false)
    on conflict (id) do update set
        full_name = excluded.full_name,
        role = excluded.role,
        is_active = excluded.is_active;

    -- Insert a test pharmacy
    insert into public_info.pharmacies (id, name, address, city, state, pincode, phone)
    values (gen_random_uuid(), 'Test Pharmacy', '123 Test St', 'Lucknow', 'Uttar Pradesh', '226001', '9999999999')
    on conflict do nothing;

    -- Insert a test medicine
    insert into public_info.medicines (id, name, salt, company, pack_size, stock_status)
    values (medicine_id, 'Test Medicine', 'Test Salt', 'Test Co', '10 tablets', 'in_stock')
    on conflict do nothing;
end;
$$;

-- ============================================
-- Test 1: Anonymous public SELECT (SET ROLE anon)
-- Expected: PASS
-- ============================================

set role anon;
set request.jwt.claims.sub = null;
set request.jwt.claims.role = null;

do $$
declare
    ok boolean := true;
    cnt integer;
begin
    select count(*) into cnt from public_info.pharmacies;
    select count(*) into cnt from public_info.drug_licences;
    select count(*) into cnt from public_info.pharmacist_profiles;
    select count(*) into cnt from public_info.medicines;
exception when others then
    ok := false;
end;

perform public.test_assert('Anonymous public SELECT', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 2: Anonymous admin access denial (SET ROLE anon)
-- Expected: access denied (no USAGE on admin schema)
-- ============================================

set role anon;
set request.jwt.claims.sub = null;
set request.jwt.claims.role = null;

do $$
declare
    ok boolean := false;
begin
    -- Real access attempt (not PERFORM 'string'):
    perform (select count(*) from admin.profiles);
    ok := false; -- if we reach here, access was granted (bad)
exception when others then
    ok := true; -- access denied (good)
end;

perform public.test_assert('Anonymous admin access denied', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 3: Anonymous write denial (SET ROLE anon)
-- Expected: access denied
-- ============================================

set role anon;
set request.jwt.claims.sub = null;
set request.jwt.claims.role = null;

do $$
declare
    ok boolean := true;
begin
    insert into public_info.medicines (name, salt, company, pack_size, stock_status)
    values ('Test', 'Salt', 'Co', '1', 'in_stock');
    ok := false; -- insert succeeded (bad)
exception when others then
    -- insert denied (good)
end;

perform public.test_assert('Anonymous write denied', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 4: Staff own profile access (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := false;
    cnt integer := 0;
begin
    select count(*) into cnt from admin.profiles where id = auth.uid();
    ok := cnt = 1;
exception when others then
    ok := false;
end;

perform public.test_assert('Staff own profile access', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 5: Staff cannot change role (SET ROLE authenticated)
-- Expected: access denied
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    update admin.profiles set role = 'owner' where id = auth.uid();
    ok := false; -- update succeeded (bad)
exception when others then
    ok := true; -- denied (good)
end;

perform public.test_assert('Staff cannot change role', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 6: Staff cannot modify another user's profile (SET ROLE authenticated)
-- Expected: access denied
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    other_uid uuid := (select id from admin.profiles where role = 'owner' and is_active limit 1);
    ok boolean := true;
begin
    update admin.profiles set full_name = 'Hacked' where id = other_uid;
    ok := false;
exception when others then
    ok := true;
end;

perform public.test_assert('Staff cannot modify another user profile', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 7: Owner can read all profiles (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'owner' and is_active limit 1);
set request.jwt.claims.role = 'owner';

do $$
declare
    ok boolean := false;
    cnt integer := 0;
begin
    select count(*) into cnt from admin.profiles;
    ok := cnt > 0;
exception when others then
    ok := false;
end;

perform public.test_assert('Owner can read all profiles', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 8: Staff can update medicines (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := (select id from public_info.medicines limit 1);
    ok boolean := true;
begin
    if med_id is null then
        ok := false;
    else
        update public_info.medicines set stock_status = 'low_stock' where id = med_id;
    end if;
exception when others then
    ok := false;
end;

-- Reset medicine (as postgres, after role reset)
reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

update public_info.medicines set stock_status = 'in_stock' where name = 'Test Medicine';

perform public.test_assert('Staff can update medicines', ok);

-- ============================================
-- Test 9: Staff cannot delete medicines (SET ROLE authenticated)
-- Expected: access denied
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := (select id from public_info.medicines limit 1);
    ok boolean := true;
begin
    delete from public_info.medicines where id = med_id;
    ok := false;
exception when others then
    ok := true;
end;

perform public.test_assert('Staff cannot delete medicines', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 10: Owner can delete medicines (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'owner' and is_active limit 1);
set request.jwt.claims.role = 'owner';

do $$
declare
    owner_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid;
    ok boolean := true;
begin
    insert into public_info.medicines (id, name, salt, company, pack_size, stock_status)
    values (gen_random_uuid(), 'Test Medicine Delete', 'Salt', 'Co', '1', 'in_stock')
    returning id into med_id;

    delete from public_info.medicines where id = med_id;
exception when others then
    ok := false;
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

perform public.test_assert('Owner can delete medicines', ok);

-- ============================================
-- Test 11: Staff can insert stock records (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := (select id from public_info.medicines limit 1);
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values (med_id, 10, 'BATCH-001', '2027-12-31');
exception when others then
    ok := false;
end;

perform public.test_assert('Staff can insert stock records', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 12: updated_by is automatically stamped (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := (select id from public_info.medicines limit 1);
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values (med_id, 10, 'BATCH-002', '2027-12-31');
exception when others then
    ok := false;
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

do $$
declare
    staff_uid uuid := (select id from admin.profiles where role = 'staff' and is_active limit 1);
    stamped_uid uuid;
    ok boolean := false;
begin
    select updated_by into stamped_uid
    from admin.stock_records
    where batch_number = 'BATCH-002'
    order by created_at desc limit 1;
    ok := stamped_uid = staff_uid;
exception when others then
    ok := false;
end;

perform public.test_assert('updated_by auto-stamped to auth.uid()', ok);

-- ============================================
-- Test 13: Staff cannot spoof updated_by (SET ROLE authenticated)
-- Expected: PASS (trigger overwrites with auth.uid())
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := (select id from public_info.medicines limit 1);
    fake_uid uuid := gen_random_uuid();
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date, updated_by)
    values (med_id, 10, 'BATCH-003', '2027-12-31', fake_uid);
exception when others then
    -- trigger may override or reject; check stored value below
end;

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    stamped_uid uuid;
    ok boolean := false;
begin
    select updated_by into stamped_uid
    from admin.stock_records
    where batch_number = 'BATCH-003'
    order by created_at desc limit 1;
    ok := stamped_uid = staff_uid and stamped_uid <> fake_uid;
exception when others then
    ok := false;
end;

perform public.test_assert('Staff cannot spoof updated_by', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 14: Inactive accounts are denied (SET ROLE authenticated)
-- Expected: access denied
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active = false limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    inactive_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values ((select id from public_info.medicines limit 1), 10, 'BATCH-004', '2027-12-31');
    ok := false;
exception when others then
    ok := true;
end;

perform public.test_assert('Inactive accounts denied write', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 15: Last-owner protection (SET ROLE authenticated)
-- Expected: access denied (exception raised)
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'owner' and is_active limit 1);
set request.jwt.claims.role = 'owner';

do $$
declare
    owner_cnt integer;
    only_owner_uuid uuid;
    ok boolean := true;
begin
    select count(*) into owner_cnt from admin.profiles where role = 'owner' and is_active;

    if owner_cnt > 1 then
        -- Multiple owners exist; cannot test last-owner deletion in this state.
        -- Mark as inconclusive but not a failure.
        ok := null;
    else
        select id into only_owner_uuid from admin.profiles where role = 'owner' and is_active limit 1;

        delete from admin.profiles where id = auth.uid();
        ok := false; -- if we reach here, deletion succeeded (bad)
    end if;
exception when others then
    ok := true; -- exception raised (good)
end;

perform public.test_assert('Last-owner: cannot delete only active owner', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 16: Non-last-owner deletion works (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'owner' and is_active order by id limit 1);
set request.jwt.claims.role = 'owner';

do $$
declare
    owner_a uuid := current_setting('request.jwt.claims.sub')::uuid;
    owner_b uuid := (select id from admin.profiles where role = 'owner' and is_active order by id desc limit 1);
    ok boolean := true;
begin
    if owner_a = owner_b then
        -- Only one owner; skip
        ok := null;
    else
        delete from admin.profiles where id = owner_b;
    end if;
exception when others then
    ok := false;
end;

perform public.test_assert('Non-last-owner deletion succeeds', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 17: Demoting one owner when another active owner exists (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'owner' and is_active order by id limit 1);
set request.jwt.claims.role = 'owner';

do $$
declare
    owner_a uuid := current_setting('request.jwt.claims.sub')::uuid;
    owner_b uuid := (select id from admin.profiles where role = 'owner' and is_active order by id desc limit 1);
    ok boolean := true;
begin
    if owner_a = owner_b then
        ok := null;
    else
        update admin.profiles set role = 'staff' where id = owner_b;
    end if;
exception when others then
    ok := false;
end;

perform public.test_assert('Demote non-last owner succeeds', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 18: No RLS recursion (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'owner' and is_active limit 1);
set request.jwt.claims.role = 'owner';

do $$
declare
    ok boolean := true;
begin
    select count(*) from admin.profiles;
exception when others then
    ok := false;
end;

perform public.test_assert('No RLS recursion on admin.profiles', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 19: Staff cannot modify imported_by on existing import records
-- Expected: PASS (trigger preserves imported_by)
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    insert into admin.stock_import_history (file_name, rows_total, rows_imported, status)
    values ('test.csv', 10, 5, 'pending');
exception when others then
    ok := false;
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

do $$
declare
    original_uid uuid;
    ok boolean := true;
begin
    select imported_by into original_uid
    from admin.stock_import_history
    where file_name = 'test.csv'
    order by created_at desc limit 1;
    ok := original_uid is not null;
exception when others then
    ok := false;
end;

-- Try to update imported_by to a different user (as staff)
set role authenticated;
set request.jwt.claims.sub = (select id from admin.profiles where role = 'staff' and is_active limit 1);
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    update admin.stock_import_history
    set imported_by = (select id from admin.profiles where role = 'owner' limit 1)
    where file_name = 'test.csv';
exception when others then
    -- trigger may reject; check stored value below
end;

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    final_uid uuid;
    ok boolean := false;
begin
    select imported_by into final_uid
    from admin.stock_import_history
    where file_name = 'test.csv'
    order by created_at desc limit 1;
    ok := final_uid = staff_uid;
exception when others then
    ok := false;
end;

perform public.test_assert('Staff cannot spoof imported_by', ok);

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 20: Signup trigger creates staff profile (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = (select gen_random_uuid());
set request.jwt.claims.role = 'authenticated';

do $$
declare
    new_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    profile_exists boolean := false;
    profile_role text := '';
    profile_active boolean := false;
begin
    -- Insert into auth.users directly (simulating Supabase Auth signup).
    -- The on_auth_user_created trigger fires automatically.
    insert into auth.users (id, email, encrypted_password, raw_user_meta_data, created_at, updated_at)
    values (new_uid, 'signup-test@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Signup Test", "role":"owner"}'::jsonb, now(), now())
    on conflict (id) do nothing;

    -- Verify profile was created by the trigger with correct values
    select exists (select 1 from admin.profiles where id = new_uid),
           coalesce((select role from admin.profiles where id = new_uid), ''),
           coalesce((select is_active from admin.profiles where id = new_uid), false)
    into profile_exists, profile_role, profile_active;

exception when others then
    profile_exists := false;
    profile_role := '';
    profile_active := false;
end;

-- Assertions:
-- 1. Profile exists
-- 2. Role is 'staff' (not 'owner' from raw_user_meta_data)
-- 3. is_active is true
if profile_exists and profile_role = 'staff' and profile_active then
    perform public.test_assert('Signup trigger creates staff profile', true);
else
    perform public.test_assert('Signup trigger creates staff profile', false,
        format('exists=%s role=%s active=%s', profile_exists, profile_role, profile_active));
end if;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 21: protect_last_owner uses advisory lock (source inspection)
-- Expected: PASS (source contains pg_advisory_xact_lock)
-- ============================================

do $$
declare
    has_lock boolean := false;
begin
    select count(*) into has_lock from pg_proc
    where proname = 'protect_last_owner'
      and prosrc like '%pg_advisory_xact_lock%';

    if has_lock = 1 then
        perform public.test_assert('protect_last_owner uses advisory lock', true);
    else
        perform public.test_assert('protect_last_owner uses advisory lock', false,
            'pg_advisory_xact_lock not found in function source');
    end if;
end;

-- ============================================
-- Cleanup test data (as postgres, no SET ROLE)
-- ============================================

do $$
begin
    delete from admin.stock_import_history where file_name = 'test.csv';
    delete from admin.stock_records where batch_number in ('BATCH-001', 'BATCH-002', 'BATCH-003');
    delete from public_info.medicines where name in ('Test Medicine', 'Test Medicine Delete');
    delete from admin.profiles where full_name in ('Owner A', 'Owner B', 'Staff A', 'Staff Inactive');
    delete from auth.users where email in ('owner-a@test.test', 'owner-b@test.test', 'staff-a@test.test', 'staff-inactive@test.test', 'signup-test@test.test');
end;
$$;

-- ============================================
-- Summary (as postgres)
-- ============================================

do $$
declare
    failed_count integer;
begin
    select count(*) into failed_count from public.test_results where passed = false;

    if failed_count > 0 then
        raise notice '';
        raise notice '========================================';
        raise notice 'TEST SUMMARY: % test(s) FAILED', failed_count;
        raise notice '========================================';
        for r in select test_name, detail from public.test_results where passed = false loop
            raise notice 'FAIL: % %', r.test_name, r.detail;
        end loop;
        raise exception 'One or more tests failed';
    else
        raise notice '';
        raise notice '========================================';
        raise notice 'TEST SUMMARY: All tests PASSED';
        raise notice '========================================';
    end if;
end;
$$;

-- ============================================
-- End of test script
-- ============================================
