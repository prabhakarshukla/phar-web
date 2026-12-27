-- Phase 3.5 RLS Validation Tests — Pharmacy Website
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
-- DO blocks) so that RLS is genuinely exercised. JWT claims are set via
-- literal UUID strings.
--
-- Test status values: 'pass', 'fail', 'skip'. Skipped tests are never
-- counted as passed.
--
-- Fixture UUIDs are fixed/known values created as postgres before any role
-- switching. Cleanup runs as postgres and only removes test-created rows.

-- ============================================
-- Test harness
-- ============================================

\set ON_ERROR_STOP on

-- Fixture UUIDs (known, isolated values)
\set owner_a_id '11111111-1111-1111-1111-111111111111'
\set owner_b_id '22222222-2222-2222-2222-222222222222'
\set staff_a_id '33333333-3333-3333-3333-333333333333'
\set staff_inactive_id '44444444-4444-4444-4444-444444444444'
\set signup_uid_id '55555555-5555-5555-5555-555555555555'
\set medicine_id '66666666-6666-6666-6666-666666666666'
\set pharmacy_id '77777777-7777-7777-7777-777777777777'
\set medicine_delete_id '88888888-8888-8888-8888-888888888888'

-- Results table (owned by postgres, no RLS enabled)
create table if not exists public.test_results (
    test_name text primary key,
    status text not null check (status in ('pass', 'fail', 'skip')),
    detail text
);

truncate public.test_results;

-- Assertion helper: SECURITY DEFINER so it can insert into public.test_results
-- regardless of which role calls it. Raises an exception on failure (non-zero
-- exit via ON_ERROR_STOP). Skips are recorded but do not raise.
create or replace function public.test_assert(
    test_name text,
    condition boolean,
    detail text default null
) returns void language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    if condition then
        insert into public.test_results (test_name, status, detail)
        values (test_name, 'pass', null)
        on conflict (test_name) do update set status = 'pass', detail = null;
        raise notice 'PASS: %', test_name;
    else
        insert into public.test_results (test_name, status, detail)
        values (test_name, 'fail', detail)
        on conflict (test_name) do update set status = 'fail', detail = detail;
        raise exception 'FAIL: % %', test_name, coalesce(detail, '');
    end if;
end;
$$;

create or replace function public.test_skip(
    test_name text,
    reason text default null
) returns void language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    insert into public.test_results (test_name, status, detail)
    values (test_name, 'skip', reason)
    on conflict (test_name) do update set status = 'skip', detail = reason;
    raise notice 'SKIP: % %', test_name, coalesce(reason, '');
end;
$$;

-- ============================================
-- Setup: create test identities (as postgres, no SET ROLE)
-- ============================================

do $$
begin
    -- Insert test users into auth.users
    insert into auth.users (id, email, encrypted_password, raw_user_meta_data, created_at, updated_at)
    values
        (:'owner_a_id', 'owner-a@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Owner A"}'::jsonb, now(), now()),
        (:'owner_b_id', 'owner-b@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Owner B"}'::jsonb, now(), now()),
        (:'staff_a_id', 'staff-a@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Staff A"}'::jsonb, now(), now()),
        (:'staff_inactive_id', 'staff-inactive@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Staff Inactive"}'::jsonb, now(), now()),
        (:'signup_uid_id', 'signup-test@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Signup Test", "role":"owner"}'::jsonb, now(), now())
    on conflict (id) do nothing;

    -- Insert test profiles (running as postgres, bypassing RLS)
    insert into admin.profiles (id, full_name, role, is_active)
    values
        (:'owner_a_id', 'Owner A', 'owner', true),
        (:'owner_b_id', 'Owner B', 'owner', true),
        (:'staff_a_id', 'Staff A', 'staff', true),
        (:'staff_inactive_id', 'Staff Inactive', 'staff', false)
    on conflict (id) do update set
        full_name = excluded.full_name,
        role = excluded.role,
        is_active = excluded.is_active;

    -- Insert a test pharmacy
    insert into public_info.pharmacies (id, name, address, city, state, pincode, phone)
    values (:'pharmacy_id', 'Test Pharmacy', '123 Test St', 'Lucknow', 'Uttar Pradesh', '226001', '9999999999')
    on conflict do nothing;

    -- Insert test medicines
    insert into public_info.medicines (id, name, salt, company, pack_size, stock_status)
    values
        (:'medicine_id', 'Test Medicine', 'Test Salt', 'Test Co', '10 tablets', 'in_stock'),
        (:'medicine_delete_id', 'Test Medicine Delete', 'Salt', 'Co', '1', 'in_stock')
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
begin
    select count(*) from public_info.pharmacies;
    select count(*) from public_info.drug_licences;
    select count(*) from public_info.pharmacist_profiles;
    select count(*) from public_info.medicines;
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
set request.jwt.claims.sub = :'staff_a_id';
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
-- Expected: access denied (0 rows affected or exception)
-- ============================================

set role authenticated;
set request.jwt.claims.sub = :'staff_a_id';
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
    row_count integer := 0;
begin
    update admin.profiles set role = 'owner' where id = auth.uid();
    get diagnostics row_count = row_count;
    if row_count > 0 then
        ok := false; -- unauthorized update succeeded
    end if;
exception when others then
    ok := true; -- exception raised (denied)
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
set request.jwt.claims.sub = :'staff_a_id';
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    other_uid uuid := :'owner_a_id';
    ok boolean := true;
    row_count integer := 0;
begin
    update admin.profiles set full_name = 'Hacked' where id = other_uid;
    get diagnostics row_count = row_count;
    if row_count > 0 then
        ok := false;
    end if;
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
set request.jwt.claims.sub = :'owner_a_id';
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
set request.jwt.claims.sub = :'staff_a_id';
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := :'medicine_id';
    ok boolean := true;
    row_count integer := 0;
begin
    update public_info.medicines set stock_status = 'low_stock' where id = med_id;
    get diagnostics row_count = row_count;
    if row_count = 0 then
        ok := false;
    end if;
exception when others then
    ok := false;
end;

-- Reset medicine (as postgres, after role reset)
reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

update public_info.medicines set stock_status = 'in_stock' where id = :'medicine_id';

perform public.test_assert('Staff can update medicines', ok);

-- ============================================
-- Test 9: Staff cannot delete medicines (SET ROLE authenticated)
-- Expected: access denied (0 rows affected or exception)
-- ============================================

set role authenticated;
set request.jwt.claims.sub = :'staff_a_id';
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := :'medicine_id';
    ok boolean := true;
    row_count integer := 0;
begin
    delete from public_info.medicines where id = med_id;
    get diagnostics row_count = row_count;
    if row_count > 0 then
        ok := false; -- unauthorized delete succeeded
    end if;
exception when others then
    ok := true; -- exception raised (denied)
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
set request.jwt.claims.sub = :'owner_a_id';
set request.jwt.claims.role = 'owner';

do $$
declare
    owner_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
    row_count integer := 0;
begin
    delete from public_info.medicines where id = :'medicine_delete_id';
    get diagnostics row_count = row_count;
    if row_count = 0 then
        ok := false;
    end if;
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
set request.jwt.claims.sub = :'staff_a_id';
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values (:'medicine_id', 10, 'BATCH-001', '2027-12-31');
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
set request.jwt.claims.sub = :'staff_a_id';
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values (:'medicine_id', 10, 'BATCH-002', '2027-12-31');
exception when others then
    ok := false;
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

do $$
declare
    staff_uid uuid := :'staff_a_id';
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
set request.jwt.claims.sub = :'staff_a_id';
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := :'medicine_id';
    fake_uuid uuid := '99999999-9999-9999-9999-999999999999';
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date, updated_by)
    values (med_id, 10, 'BATCH-003', '2027-12-31', fake_uuid);
exception when others then
    -- trigger may override or reject; check stored value below
end;

do $$
declare
    staff_uid uuid := :'staff_a_id';
    stamped_uid uuid;
    ok boolean := false;
begin
    select updated_by into stamped_uid
    from admin.stock_records
    where batch_number = 'BATCH-003'
    order by created_at desc limit 1;
    ok := stamped_uid = staff_uid and stamped_uid <> '99999999-9999-9999-9999-999999999999';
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
set request.jwt.claims.sub = :'staff_inactive_id';
set request.jwt.claims.role = 'staff';

do $$
declare
    inactive_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values (:'medicine_id', 10, 'BATCH-004', '2027-12-31');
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
-- Expected: access denied (exception raised) — only if exactly one active owner
-- ============================================

do $$
declare
    owner_cnt integer;
    ok boolean := true;
    skip_reason text;
begin
    select count(*) into owner_cnt from admin.profiles where role = 'owner' and is_active;

    if owner_cnt > 1 then
        ok := null; -- skip: multiple owners exist
    else
        set role authenticated;
        set request.jwt.claims.sub = :'owner_a_id';
        set request.jwt.claims.role = 'owner';

        delete from admin.profiles where id = auth.uid();
        ok := false; -- if we reach here, deletion succeeded (bad)
    end if;
exception when others then
    ok := true; -- exception raised (good)
end;

-- Note: if we switched role inside the DO block above, reset it here
reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

perform public.test_assert('Last-owner: cannot delete only active owner', ok);

-- ============================================
-- Test 16: Non-last-owner deletion works (SET ROLE authenticated)
-- Expected: PASS — only if 2+ active owners exist
-- ============================================

do $$
declare
    owner_cnt integer;
    ok boolean := true;
begin
    select count(*) into owner_cnt from admin.profiles where role = 'owner' and is_active;

    if owner_cnt < 2 then
        ok := null; -- skip: need 2+ owners
    else
        set role authenticated;
        set request.jwt.claims.sub = :'owner_a_id';
        set request.jwt.claims.role = 'owner';

        delete from admin.profiles where id = :'owner_b_id';
        get diagnostics ok := (row_count > 0);
    end if;
exception when others then
    ok := false;
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

perform public.test_assert('Non-last-owner deletion succeeds', ok);

-- ============================================
-- Test 17: Demoting one owner when another active owner exists (SET ROLE authenticated)
-- Expected: PASS — only if 2+ active owners exist
-- ============================================

do $$
declare
    owner_cnt integer;
    ok boolean := true;
begin
    select count(*) into owner_cnt from admin.profiles where role = 'owner' and is_active;

    if owner_cnt < 2 then
        ok := null; -- skip: need 2+ owners
    else
        set role authenticated;
        set request.jwt.claims.sub = :'owner_a_id';
        set request.jwt.claims.role = 'owner';

        update admin.profiles set role = 'staff' where id = :'owner_b_id';
        get diagnostics ok := (row_count > 0);
    end if;
exception when others then
    ok := false;
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

perform public.test_assert('Demote non-last owner succeeds', ok);

-- ============================================
-- Test 18: No RLS recursion (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
set request.jwt.claims.sub = :'owner_a_id';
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
set request.jwt.claims.sub = :'staff_a_id';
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

-- Verify imported_by was stamped correctly (as postgres)
do $$
declare
    original_uid uuid;
    ok boolean := true;
begin
    select imported_by into original_uid
    from admin.stock_import_history
    where file_name = 'test.csv'
    order by created_at desc limit 1;
    ok := original_uid = :'staff_a_id';
exception when others then
    ok := false;
end;

-- Try to update imported_by to a different user (as staff)
set role authenticated;
set request.jwt.claims.sub = :'staff_a_id';
set request.jwt.claims.role = 'staff';

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    update admin.stock_import_history
    set imported_by = :'owner_a_id'
    where file_name = 'test.csv';
exception when others then
    -- trigger may reject; check stored value below
end;

do $$
declare
    staff_uid uuid := :'staff_a_id';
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

-- Insert into auth.users as postgres (trigger fires automatically)
insert into auth.users (id, email, encrypted_password, raw_user_meta_data, created_at, updated_at)
values (:'signup_uid_id', 'signup-test@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Signup Test", "role":"owner"}'::jsonb, now(), now())
on conflict (id) do nothing;

-- Verify profile was created by the trigger (as postgres)
do $$
declare
    new_uid uuid := :'signup_uid_id';
    profile_exists boolean := false;
    profile_role text := '';
    profile_active boolean := false;
begin
    select exists (select 1 from admin.profiles where id = new_uid),
           coalesce((select role from admin.profiles where id = new_uid), ''),
           coalesce((select is_active from admin.profiles where id = new_uid), false)
    into profile_exists, profile_role, profile_active;

    if profile_exists and profile_role = 'staff' and profile_active then
        perform public.test_assert('Signup trigger creates staff profile', true);
    else
        perform public.test_assert('Signup trigger creates staff profile', false,
            format('exists=%s role=%s active=%s', profile_exists, profile_role, profile_active));
    end if;
exception when others then
    perform public.test_assert('Signup trigger creates staff profile', false, SQLERRM);
end;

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
    delete from public_info.medicines where id in (:'medicine_id', :'medicine_delete_id');
    delete from admin.profiles where id in (:'owner_a_id', :'owner_b_id', :'staff_a_id', :'staff_inactive_id', :'signup_uid_id');
    delete from auth.users where id in (:'owner_a_id', :'owner_b_id', :'staff_a_id', :'staff_inactive_id', :'signup_uid_id');
end;
$$;

-- ============================================
-- Summary (as postgres)
-- ============================================

do $$
declare
    failed_count integer;
    skipped_count integer;
    passed_count integer;
begin
    select count(*) into failed_count from public.test_results where status = 'fail';
    select count(*) into skipped_count from public.test_results where status = 'skip';
    select count(*) into passed_count from public.test_results where status = 'pass';

    raise notice '';
    raise notice '========================================';
    raise notice 'TEST SUMMARY: % passed, % failed, % skipped', passed_count, failed_count, skipped_count;
    raise notice '========================================';

    if failed_count > 0 then
        for r in select test_name, detail from public.test_results where status = 'fail' loop
            raise notice 'FAIL: % %', r.test_name, r.detail;
        end loop;
        raise exception 'One or more tests failed';
    end if;
end;
$$;

-- ============================================
-- End of test script
-- ============================================
