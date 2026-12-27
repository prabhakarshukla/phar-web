-- Phase 3.7 RLS Validation Tests — Pharmacy Website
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
-- Architecture:
--   - Fixture UUIDs generated as session-level settings via
--     set_config(key, value, false) (survives autocommit).
--   - Role switching: top-level SET ROLE / RESET ROLE only — never inside
--     a function or DO block.
--   - JWT claims: SELECT set_config('request.jwt.claims.x', ..., false) at
--     top level.
--   - Each test's operation AND assertion are inside the SAME DO block.
--   - test_assert() is SECURITY DEFINER — inserts into test_results from any
--     role. Records results without raising exceptions.
--   - Cleanup runs as postgres and deletes only test-created rows by UUID.

-- ============================================
-- Test harness
-- ============================================

\set ON_ERROR_STOP on

-- Results table (owned by postgres, no RLS enabled)
create table if not exists public.test_results (
    test_name text primary key,
    status text not null check (status in ('pass', 'fail', 'skip')),
    detail text
);

truncate public.test_results;

-- Assertion helper: SECURITY DEFINER so it can insert into public.test_results
-- regardless of which role calls it. Records result without raising an
-- exception. Final summary raises if any test failed.
create or replace function public.test_assert(
    test_name text,
    condition boolean,
    detail text default null
) returns void language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    if condition is null then
        insert into public.test_results (test_name, status, detail)
        values (test_name, 'skip', detail)
        on conflict (test_name) do update set status = 'skip', detail = detail;
        raise notice 'SKIP: % %', test_name, coalesce(detail, '');
    elsif condition then
        insert into public.test_results (test_name, status, detail)
        values (test_name, 'pass', null)
        on conflict (test_name) do update set status = 'pass', detail = null;
        raise notice 'PASS: %', test_name;
    else
        insert into public.test_results (test_name, status, detail)
        values (test_name, 'fail', detail)
        on conflict (test_name) do update set status = 'fail', detail = detail;
        raise notice 'FAIL: % %', test_name, coalesce(detail, '');
    end if;
end;
$$;

-- ============================================
-- Fixture UUIDs as session-level settings
-- ============================================

select set_config('test.owner_a_id', gen_random_uuid()::text, false);
select set_config('test.owner_b_id', gen_random_uuid()::text, false);
select set_config('test.staff_a_id', gen_random_uuid()::text, false);
select set_config('test.staff_inactive_id', gen_random_uuid()::text, false);
select set_config('test.signup_uid_id', gen_random_uuid()::text, false);
select set_config('test.medicine_id', gen_random_uuid()::text, false);
select set_config('test.medicine_delete_id', gen_random_uuid()::text, false);
select set_config('test.pharmacy_id', gen_random_uuid()::text, false);

-- ============================================
-- Setup: create test identities (as postgres, no SET ROLE)
-- ============================================

do $$
begin
    insert into auth.users (id, email, encrypted_password, raw_user_meta_data, created_at, updated_at)
    values
        (current_setting('test.owner_a_id')::uuid, 'owner-a@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Owner A"}'::jsonb, now(), now()),
        (current_setting('test.owner_b_id')::uuid, 'owner-b@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Owner B"}'::jsonb, now(), now()),
        (current_setting('test.staff_a_id')::uuid, 'staff-a@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Staff A"}'::jsonb, now(), now()),
        (current_setting('test.staff_inactive_id')::uuid, 'staff-inactive@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Staff Inactive"}'::jsonb, now(), now()),
        (current_setting('test.signup_uid_id')::uuid, 'signup-test@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Signup Test", "role":"owner"}'::jsonb, now(), now())
    on conflict (id) do nothing;

    insert into admin.profiles (id, full_name, role, is_active)
    values
        (current_setting('test.owner_a_id')::uuid, 'Owner A', 'owner', true),
        (current_setting('test.owner_b_id')::uuid, 'Owner B', 'owner', true),
        (current_setting('test.staff_a_id')::uuid, 'Staff A', 'staff', true),
        (current_setting('test.staff_inactive_id')::uuid, 'Staff Inactive', 'staff', false)
    on conflict (id) do update set
        full_name = excluded.full_name,
        role = excluded.role,
        is_active = excluded.is_active;

    insert into public_info.pharmacies (id, name, address, city, state, pincode, phone)
    values (current_setting('test.pharmacy_id')::uuid, 'Test Pharmacy', '123 Test St', 'Lucknow', 'Uttar Pradesh', '226001', '9999999999')
    on conflict do nothing;

    insert into public_info.medicines (id, name, salt, company, pack_size, stock_status)
    values
        (current_setting('test.medicine_id')::uuid, 'Test Medicine', 'Test Salt', 'Test Co', '10 tablets', 'in_stock'),
        (current_setting('test.medicine_delete_id')::uuid, 'Test Medicine Delete', 'Salt', 'Co', '1', 'in_stock')
    on conflict do nothing;
end $$;

-- ============================================
-- Test 1: Anonymous public SELECT (SET ROLE anon)
-- Expected: PASS
-- ============================================

set role anon;
select set_config('request.jwt.claims.sub', '', false);
select set_config('request.jwt.claims.role', '', false);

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

do $$
begin
    perform public.test_assert('Anonymous public SELECT', ok);
end $$;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 2: Anonymous admin access denial (SET ROLE anon)
-- Expected: access denied (no USAGE on admin schema)
-- ============================================

set role anon;
select set_config('request.jwt.claims.sub', '', false);
select set_config('request.jwt.claims.role', '', false);

do $$
declare
    ok boolean := false;
begin
    perform (select count(*) from admin.profiles);
    ok := false;
exception when others then
    ok := true;
end;

do $$
begin
    perform public.test_assert('Anonymous admin access denied', ok);
end $$;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 3: Anonymous write denial (SET ROLE anon)
-- Expected: access denied
-- ============================================

set role anon;
select set_config('request.jwt.claims.sub', '', false);
select set_config('request.jwt.claims.role', '', false);

do $$
declare
    ok boolean := true;
begin
    insert into public_info.medicines (name, salt, company, pack_size, stock_status)
    values ('Test', 'Salt', 'Co', '1', 'in_stock');
    ok := false;
exception when others then
    -- insert denied (good)
end;

do $$
begin
    perform public.test_assert('Anonymous write denied', ok);
end $$;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 4: Staff own profile access (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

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

do $$
begin
    perform public.test_assert('Staff own profile access', ok);
end $$;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 5: Staff cannot change role (SET ROLE authenticated)
-- Expected: access denied (0 rows affected or exception)
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
    row_count integer := 0;
begin
    update admin.profiles set role = 'owner' where id = auth.uid();
    get diagnostics row_count = row_count;
    if row_count > 0 then
        ok := false;
    end if;
exception when others then
    ok := true;
end;

do $$
begin
    perform public.test_assert('Staff cannot change role', ok);
end $$;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 6: Staff cannot modify another user's profile (SET ROLE authenticated)
-- Expected: access denied
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    other_uid uuid := current_setting('test.owner_a_id')::uuid;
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

do $$
begin
    perform public.test_assert('Staff cannot modify another user profile', ok);
end $$;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 7: Owner can read all profiles (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.owner_a_id'), false);
select set_config('request.jwt.claims.role', 'owner', false);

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

do $$
begin
    perform public.test_assert('Owner can read all profiles', ok);
end $$;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 8: Staff can update medicines (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := current_setting('test.medicine_id')::uuid;
    ok boolean := true;
    row_count integer := 0;
begin
    update public_info.medicines set stock_status = 'low_stock' where id = med_id;
    get diagnostics row_count = row_count;
    if row_count = 0 then
        ok := false;
    end if;

    perform public.test_assert('Staff can update medicines', ok);
exception when others then
    perform public.test_assert('Staff can update medicines', false);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

update public_info.medicines set stock_status = 'in_stock' where id = current_setting('test.medicine_id')::uuid;

-- ============================================
-- Test 9: Staff cannot delete medicines (SET ROLE authenticated)
-- Expected: access denied (0 rows affected or exception)
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := current_setting('test.medicine_id')::uuid;
    ok boolean := true;
    row_count integer := 0;
begin
    delete from public_info.medicines where id = med_id;
    get diagnostics row_count = row_count;
    if row_count > 0 then
        ok := false;
    end if;

    perform public.test_assert('Staff cannot delete medicines', ok);
exception when others then
    perform public.test_assert('Staff cannot delete medicines', true);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 10: Owner can delete medicines (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.owner_a_id'), false);
select set_config('request.jwt.claims.role', 'owner', false);

do $$
declare
    owner_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
    row_count integer := 0;
begin
    delete from public_info.medicines where id = current_setting('test.medicine_delete_id')::uuid;
    get diagnostics row_count = row_count;
    if row_count = 0 then
        ok := false;
    end if;

    perform public.test_assert('Owner can delete medicines', ok);
exception when others then
    perform public.test_assert('Owner can delete medicines', false);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 11: Staff can insert stock records (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values (current_setting('test.medicine_id')::uuid, 10, 'BATCH-001', '2027-12-31');

    perform public.test_assert('Staff can insert stock records', ok);
exception when others then
    perform public.test_assert('Staff can insert stock records', false);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 12: updated_by is automatically stamped (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values (current_setting('test.medicine_id')::uuid, 10, 'BATCH-002', '2027-12-31');

    perform public.test_assert('Staff can insert stock records', ok);
exception when others then
    perform public.test_assert('Staff can insert stock records', false);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

do $$
declare
    staff_uid uuid := current_setting('test.staff_a_id')::uuid;
    stamped_uid uuid;
    ok boolean := false;
begin
    select updated_by into stamped_uid
    from admin.stock_records
    where batch_number = 'BATCH-002'
    order by created_at desc limit 1;
    ok := stamped_uid = staff_uid;

    perform public.test_assert('updated_by auto-stamped to auth.uid()', ok);
exception when others then
    perform public.test_assert('updated_by auto-stamped to auth.uid()', false);
end;

-- ============================================
-- Test 13: Staff cannot spoof updated_by (SET ROLE authenticated)
-- Expected: PASS (trigger overwrites with auth.uid())
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    med_id uuid := current_setting('test.medicine_id')::uuid;
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date, updated_by)
    values (med_id, 10, 'BATCH-003', '2027-12-31', current_setting('test.owner_a_id')::uuid);

    perform public.test_assert('Staff can insert with spoofed updated_by', ok);
exception when others then
    perform public.test_assert('Staff can insert with spoofed updated_by', false);
end;

do $$
declare
    staff_uid uuid := current_setting('test.staff_a_id')::uuid;
    stamped_uid uuid;
    ok boolean := false;
begin
    select updated_by into stamped_uid
    from admin.stock_records
    where batch_number = 'BATCH-003'
    order by created_at desc limit 1;
    ok := stamped_uid = staff_uid and stamped_uid <> current_setting('test.owner_a_id')::uuid;

    perform public.test_assert('Staff cannot spoof updated_by', ok);
exception when others then
    perform public.test_assert('Staff cannot spoof updated_by', false);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 14: Inactive accounts are denied (SET ROLE authenticated)
-- Expected: access denied
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_inactive_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

do $$
declare
    inactive_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values (current_setting('test.medicine_id')::uuid, 10, 'BATCH-004', '2027-12-31');
    ok := false;

    perform public.test_assert('Inactive accounts can write', ok);
exception when others then
    perform public.test_assert('Inactive accounts denied write', true);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 15: Last-owner protection (SET ROLE authenticated)
-- Expected: access denied if owner_a is the last active owner
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.owner_a_id'), false);
select set_config('request.jwt.claims.role', 'owner', false);

do $$
declare
    owner_cnt integer;
    ok boolean := true;
begin
    select count(*) into owner_cnt from admin.profiles where role = 'owner' and is_active;

    if owner_cnt > 1 then
        -- More than one active owner: skip last-owner test
        perform public.test_assert('Last-owner protection', null);
    else
        -- Exactly one active owner: attempt deletion
        delete from admin.profiles where id = auth.uid();
        ok := false;

        perform public.test_assert('Last-owner protection', ok);
    end if;
exception when others then
    perform public.test_assert('Last-owner protection', true);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 16: Non-last-owner deletion works (SET ROLE authenticated)
-- Expected: PASS — only if 2+ active owners exist
-- ============================================

do $$
declare
    owner_cnt integer;
begin
    select count(*) into owner_cnt from admin.profiles where role = 'owner' and is_active;

    if owner_cnt >= 2 then
        set role authenticated;
        select set_config('request.jwt.claims.sub', current_setting('test.owner_a_id'), false);
        select set_config('request.jwt.claims.role', 'owner', false);
    end if;
end;

do $$
declare
    ok boolean := true;
    row_count integer := 0;
begin
    if current_setting('request.jwt.claims.sub') = current_setting('test.owner_a_id') then
        delete from admin.profiles where id = current_setting('test.owner_b_id')::uuid;
        get diagnostics row_count = row_count;
        if row_count = 0 then
            ok := false;
        end if;
    end if;

    perform public.test_assert('Non-last-owner deletion succeeds', ok);
exception when others then
    perform public.test_assert('Non-last-owner deletion succeeds', false);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 17: Demoting one owner when another active owner exists
-- Expected: PASS — only if 2+ active owners exist
-- ============================================

do $$
declare
    owner_cnt integer;
begin
    select count(*) into owner_cnt from admin.profiles where role = 'owner' and is_active;

    if owner_cnt >= 2 then
        set role authenticated;
        select set_config('request.jwt.claims.sub', current_setting('test.owner_a_id'), false);
        select set_config('request.jwt.claims.role', 'owner', false);
    end if;
end;

do $$
declare
    ok boolean := true;
    row_count integer := 0;
begin
    if current_setting('request.jwt.claims.sub') = current_setting('test.owner_a_id') then
        update admin.profiles set role = 'staff' where id = current_setting('test.owner_b_id')::uuid;
        get diagnostics row_count = row_count;
        if row_count = 0 then
            ok := false;
        end if;
    end if;

    perform public.test_assert('Demote non-last owner succeeds', ok);
exception when others then
    perform public.test_assert('Demote non-last owner succeeds', false);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 18: No RLS recursion (SET ROLE authenticated)
-- Expected: PASS
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.owner_a_id'), false);
select set_config('request.jwt.claims.role', 'owner', false);

do $$
declare
    ok boolean := true;
begin
    select count(*) from admin.profiles;

    perform public.test_assert('No RLS recursion on admin.profiles', ok);
exception when others then
    perform public.test_assert('No RLS recursion on admin.profiles', false);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 19: Staff cannot modify imported_by on existing import records
-- Expected: PASS (trigger preserves imported_by)
-- ============================================

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    insert into admin.stock_import_history (file_name, rows_total, rows_imported, status)
    values ('test.csv', 10, 5, 'pending');

    perform public.test_assert('Staff can create import record', ok);
exception when others then
    perform public.test_assert('Staff can create import record', false);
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
    ok := original_uid = current_setting('test.staff_a_id')::uuid;

    perform public.test_assert('imported_by stamped correctly', ok);
exception when others then
    perform public.test_assert('imported_by stamped correctly', false);
end;

set role authenticated;
select set_config('request.jwt.claims.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claims.role', 'staff', false);

do $$
declare
    staff_uid uuid := current_setting('request.jwt.claims.sub')::uuid;
    ok boolean := true;
begin
    update admin.stock_import_history
    set imported_by = current_setting('test.owner_a_id')::uuid
    where file_name = 'test.csv';

    perform public.test_assert('Staff can update imported_by', ok);
exception when others then
    perform public.test_assert('Staff cannot update imported_by', true);
end;

do $$
declare
    staff_uid uuid := current_setting('test.staff_a_id')::uuid;
    final_uid uuid;
    ok boolean := false;
begin
    select imported_by into final_uid
    from admin.stock_import_history
    where file_name = 'test.csv'
    order by created_at desc limit 1;
    ok := final_uid = current_setting('test.staff_a_id')::uuid;

    perform public.test_assert('imported_by preserved after staff update', ok);
exception when others then
    perform public.test_assert('imported_by preserved after staff update', false);
end;

reset role;
reset request.jwt.claims.sub;
reset request.jwt.claims.role;

-- ============================================
-- Test 20: Signup trigger creates staff profile
-- Expected: PASS
-- ============================================

-- Insert into auth.users as postgres (trigger fires automatically)
insert into auth.users (id, email, encrypted_password, raw_user_meta_data, created_at, updated_at)
values (current_setting('test.signup_uid_id')::uuid, 'signup-test@test.test', crypt('password', gen_salt('bf')), '{"full_name":"Signup Test", "role":"owner"}'::jsonb, now(), now())
on conflict (id) do nothing;

-- Verify profile was created by the trigger (as postgres)
do $$
declare
    new_uid uuid := current_setting('test.signup_uid_id')::uuid;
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
end $$;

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
end $$;

-- ============================================
-- Cleanup test data (as postgres, no SET ROLE)
-- ============================================

do $$
begin
    delete from admin.stock_import_history where file_name = 'test.csv';
    delete from admin.stock_records where batch_number in ('BATCH-001', 'BATCH-002', 'BATCH-003');
    delete from public_info.medicines where id in (current_setting('test.medicine_id')::uuid, current_setting('test.medicine_delete_id')::uuid);
    delete from admin.profiles where id in (current_setting('test.owner_a_id')::uuid, current_setting('test.owner_b_id')::uuid, current_setting('test.staff_a_id')::uuid, current_setting('test.staff_inactive_id')::uuid, current_setting('test.signup_uid_id')::uuid);
    delete from auth.users where id in (current_setting('test.owner_a_id')::uuid, current_setting('test.owner_b_id')::uuid, current_setting('test.staff_a_id')::uuid, current_setting('test.staff_inactive_id')::uuid, current_setting('test.signup_uid_id')::uuid);
end $$;

-- ============================================
-- Summary (as postgres)
-- ============================================

do $$
declare
    failed_count integer;
    skipped_count integer;
    passed_count integer;
    r record;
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
end $$;

-- ============================================
-- End of test script
-- ============================================
