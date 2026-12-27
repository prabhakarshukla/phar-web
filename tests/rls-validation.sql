-- Phase 3.8 RLS Validation Tests — Pharmacy Website
--
-- Executable SQL validation script for supabase/migrations/001_initial_schema.sql.
-- Run ONLY against a disposable local PostgreSQL/Supabase test database
-- (never against a production or client database).
--
-- IMPORTANT: No local PostgreSQL/Supabase instance is installed in the authoring
-- environment. This script has been statically reviewed only and has NOT been
-- executed against PostgreSQL or Supabase.
--
-- Prerequisites:
--   1. Disposable PostgreSQL/Supabase test database with auth.users and auth.uid()
--   2. Migration applied: supabase/migrations/001_initial_schema.sql
--   3. psql client installed
--   4. Run as postgres/superuser
--
-- Usage:
--   psql -d <test_database> -v ON_ERROR_STOP=on -f tests/rls-validation.sql
--
-- Design notes:
--   - Uses a session-scoped TEMP table (pg_temp.rls_test_results) so no permanent
--     test table remains after the session ends.
--   - Creates a temporary SECURITY DEFINER helper (public._rls_test_assert) solely
--     to record results from anon/authenticated roles, and DROPs it before exit
--     (even when tests fail).
--   - Sets Supabase JWT claims via JSON request.jwt.claims AND legacy
--     request.jwt.claim.sub / request.jwt.claim.role.
--   - Switches PostgreSQL roles ONLY at top level (never inside DO blocks).
--   - Uses run-scoped UUIDs and a unique run_tag; never overwrites pre-existing rows.
--   - Negative tests assert specific SQLSTATEs (e.g., 42501 or P0001 with expected
--     message) or exact affected row counts; unrelated exceptions always FAIL.
--   - Skipped tests are recorded as 'skip', never 'pass'.
--   - Final summary drops public._rls_test_assert and raises an exception if any
--     test recorded 'fail', producing a non-zero exit code under ON_ERROR_STOP.

\set ON_ERROR_STOP on

-- ============================================
-- Test harness setup (postgres/superuser)
-- ============================================

create temp table rls_test_results (
    test_name text primary key,
    status text not null check (status in ('pass', 'fail', 'skip')),
    detail text
);

create or replace function public._rls_test_assert(
    p_test_name text,
    p_status text,
    p_detail text default null
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
    if p_status not in ('pass', 'fail', 'skip') then
        raise exception 'Invalid test status: %', p_status;
    end if;

    insert into pg_temp.rls_test_results (test_name, status, detail)
    values (p_test_name, p_status, p_detail)
    on conflict (test_name) do update
        set status = excluded.status,
            detail = excluded.detail;

    if p_status = 'pass' then
        raise notice 'PASS: %', p_test_name;
    elsif p_status = 'skip' then
        raise notice 'SKIP: % — %', p_test_name, coalesce(p_detail, 'no reason given');
    else
        raise notice 'FAIL: % — %', p_test_name, coalesce(p_detail, 'assertion failed');
    end if;
end;
$$;

revoke execute on function public._rls_test_assert(text, text, text) from public;
grant execute on function public._rls_test_assert(text, text, text) to anon, authenticated;

-- ============================================
-- Session-scoped unique fixture identifiers
-- ============================================

select set_config('test.run_tag', replace(gen_random_uuid()::text, '-', ''), false);
select set_config('test.owner_a_id', gen_random_uuid()::text, false);
select set_config('test.owner_b_id', gen_random_uuid()::text, false);
select set_config('test.staff_a_id', gen_random_uuid()::text, false);
select set_config('test.staff_inactive_id', gen_random_uuid()::text, false);
select set_config('test.signup_uid_id', gen_random_uuid()::text, false);
select set_config('test.pharmacy_id', gen_random_uuid()::text, false);
select set_config('test.licence_id', gen_random_uuid()::text, false);
select set_config('test.licence_doc_id', gen_random_uuid()::text, false);
select set_config('test.medicine_id', gen_random_uuid()::text, false);
select set_config('test.medicine_delete_id', gen_random_uuid()::text, false);
select set_config('test.staff_import_id', gen_random_uuid()::text, false);
select set_config('test.owner_import_id', gen_random_uuid()::text, false);

-- Check whether any active owners already exist before fixture creation.
-- If none exist (disposable DB), we can cleanly run isolated 1-owner tests
-- before creating owner_b.
select set_config(
    'test.preexisting_active_owners',
    (select count(*)::text from admin.profiles where role = 'owner' and is_active),
    false
);

-- ============================================
-- Fixture creation (as postgres; NO owner_b yet, NO signup_uid_id yet)
-- ============================================

do $$
declare
    v_tag text := current_setting('test.run_tag');
    v_dummy_hash text := '$2a$06$rlsTestPlaceholderHashDoNotUseInProduction00000000000';
    v_owner_a uuid := current_setting('test.owner_a_id')::uuid;
    v_staff_a uuid := current_setting('test.staff_a_id')::uuid;
    v_staff_inactive uuid := current_setting('test.staff_inactive_id')::uuid;
    v_pharmacy uuid := current_setting('test.pharmacy_id')::uuid;
    v_licence uuid := current_setting('test.licence_id')::uuid;
    v_licence_doc uuid := current_setting('test.licence_doc_id')::uuid;
    v_med uuid := current_setting('test.medicine_id')::uuid;
    v_med_del uuid := current_setting('test.medicine_delete_id')::uuid;
begin
    insert into auth.users (id, email, encrypted_password, raw_user_meta_data, created_at, updated_at)
    values
        (v_owner_a, 'owner-a-' || v_tag || '@example.invalid', v_dummy_hash, '{"full_name":"RLS Owner A"}'::jsonb, now(), now()),
        (v_staff_a, 'staff-a-' || v_tag || '@example.invalid', v_dummy_hash, '{"full_name":"RLS Staff A"}'::jsonb, now(), now()),
        (v_staff_inactive, 'staff-inact-' || v_tag || '@example.invalid', v_dummy_hash, '{"full_name":"RLS Staff Inactive"}'::jsonb, now(), now());

    -- Promote owner_a and deactivate staff_inactive (trigger created staff rows on insert above)
    update admin.profiles set full_name = 'RLS Owner A', role = 'owner', is_active = true where id = v_owner_a;
    update admin.profiles set full_name = 'RLS Staff A', role = 'staff', is_active = true where id = v_staff_a;
    update admin.profiles set full_name = 'RLS Staff Inactive', role = 'staff', is_active = false where id = v_staff_inactive;

    insert into public_info.pharmacies (id, name, address, city, state, pincode, phone)
    values (v_pharmacy, 'RLS Test Pharmacy ' || v_tag, '1 Test Road', 'Lucknow', 'Uttar Pradesh', '226001', '9000000000');

    insert into public_info.drug_licences (id, pharmacy_id, licence_number, licence_type, issuing_authority)
    values (v_licence, v_pharmacy, 'RLS-LIC-' || v_tag, 'Retail', 'Test Authority');

    insert into admin.licence_documents (id, drug_licence_id, document_url)
    values (v_licence_doc, v_licence, 'https://example.invalid/rls-initial-' || v_tag || '.pdf');

    insert into public_info.medicines (id, name, salt, company, pack_size, stock_status)
    values
        (v_med, 'RLS Med ' || v_tag, 'Salt ' || v_tag, 'Co ' || v_tag, '10 tabs', 'in_stock'),
        (v_med_del, 'RLS Med Del ' || v_tag, 'Salt Del ' || v_tag, 'Co ' || v_tag, '10 tabs', 'in_stock');
end $$;

-- ============================================
-- T01: Anonymous public SELECT
-- ============================================

set role anon;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', '', false);
select set_config('request.jwt.claim.role', '', false);

do $$
declare
    v_cnt bigint;
begin
    select count(*) into v_cnt from public_info.pharmacies;
    select count(*) into v_cnt from public_info.drug_licences;
    select count(*) into v_cnt from public_info.pharmacist_profiles;
    select count(*) into v_cnt from public_info.medicines;
    perform public._rls_test_assert('T01_anon_public_select', 'pass', null);
exception when others then
    perform public._rls_test_assert('T01_anon_public_select', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

reset role;

-- ============================================
-- T02: Anonymous admin schema access denied (42501)
-- ============================================

set role anon;

do $$
declare
    v_cnt bigint;
begin
    select count(*) into v_cnt from admin.profiles;
    perform public._rls_test_assert('T02_anon_admin_denied', 'fail', 'anon was allowed to SELECT admin.profiles');
exception
    when insufficient_privilege then
        perform public._rls_test_assert('T02_anon_admin_denied', 'pass', null);
    when others then
        perform public._rls_test_assert('T02_anon_admin_denied', 'fail', format('Unexpected SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

reset role;

-- ============================================
-- T03: Anonymous write denial on public_info.medicines (42501)
-- ============================================

set role anon;

do $$
declare
    v_tag text := current_setting('test.run_tag');
begin
    insert into public_info.medicines (name, salt, company, pack_size, stock_status)
    values ('Anon Med ' || v_tag, 'Salt', 'Co', '1', 'in_stock');
    perform public._rls_test_assert('T03_anon_write_denied', 'fail', 'anon was allowed to INSERT into public_info.medicines');
exception
    when insufficient_privilege then
        perform public._rls_test_assert('T03_anon_write_denied', 'pass', null);
    when others then
        perform public._rls_test_assert('T03_anon_write_denied', 'fail', format('Unexpected SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

reset role;

-- ============================================
-- T04: Active staff can read own profile only
-- ============================================

set role authenticated;
select set_config(
    'request.jwt.claims',
    json_build_object('sub', current_setting('test.staff_a_id'), 'role', 'authenticated', 'aud', 'authenticated')::text,
    false
);
select set_config('request.jwt.claim.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claim.role', 'authenticated', false);

do $$
declare
    v_staff_uid uuid := current_setting('test.staff_a_id')::uuid;
    v_total bigint;
    v_own bigint;
begin
    select count(*) into v_total from admin.profiles;
    select count(*) into v_own from admin.profiles where id = v_staff_uid;
    if v_own = 1 and v_total = 1 then
        perform public._rls_test_assert('T04_staff_read_own_profile', 'pass', null);
    else
        perform public._rls_test_assert('T04_staff_read_own_profile', 'fail', format('own=%s total=%s (expected 1 and 1)', v_own, v_total));
    end if;
exception when others then
    perform public._rls_test_assert('T04_staff_read_own_profile', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- ============================================
-- T05: Active staff cannot escalate own role to owner
-- ============================================

do $$
declare
    v_staff_uid uuid := current_setting('test.staff_a_id')::uuid;
    v_row_count integer;
begin
    update admin.profiles set role = 'owner' where id = v_staff_uid;
    get diagnostics v_row_count = row_count;
    if v_row_count = 0 then
        perform public._rls_test_assert('T05_staff_cannot_change_role', 'pass', null);
    else
        perform public._rls_test_assert('T05_staff_cannot_change_role', 'fail', format('staff updated %s row(s)', v_row_count));
    end if;
exception
    when insufficient_privilege then
        perform public._rls_test_assert('T05_staff_cannot_change_role', 'pass', null);
    when others then
        perform public._rls_test_assert('T05_staff_cannot_change_role', 'fail', format('Unexpected SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- ============================================
-- T06: Active staff cannot modify another user's profile
-- ============================================

do $$
declare
    v_owner_uid uuid := current_setting('test.owner_a_id')::uuid;
    v_row_count integer;
begin
    update admin.profiles set full_name = 'Tampered' where id = v_owner_uid;
    get diagnostics v_row_count = row_count;
    if v_row_count = 0 then
        perform public._rls_test_assert('T06_staff_cannot_modify_other_profile', 'pass', null);
    else
        perform public._rls_test_assert('T06_staff_cannot_modify_other_profile', 'fail', format('staff updated %s row(s)', v_row_count));
    end if;
exception
    when insufficient_privilege then
        perform public._rls_test_assert('T06_staff_cannot_modify_other_profile', 'pass', null);
    when others then
        perform public._rls_test_assert('T06_staff_cannot_modify_other_profile', 'fail', format('Unexpected SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- ============================================
-- T08: Active staff can update medicines
-- ============================================

do $$
declare
    v_med_id uuid := current_setting('test.medicine_id')::uuid;
    v_row_count integer;
begin
    update public_info.medicines set stock_status = 'low_stock' where id = v_med_id;
    get diagnostics v_row_count = row_count;
    if v_row_count = 1 then
        perform public._rls_test_assert('T08_staff_update_medicines', 'pass', null);
    else
        perform public._rls_test_assert('T08_staff_update_medicines', 'fail', format('updated %s row(s), expected 1', v_row_count));
    end if;
exception when others then
    perform public._rls_test_assert('T08_staff_update_medicines', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- ============================================
-- T09: Active staff cannot delete medicines
-- ============================================

do $$
declare
    v_med_id uuid := current_setting('test.medicine_id')::uuid;
    v_row_count integer;
begin
    delete from public_info.medicines where id = v_med_id;
    get diagnostics v_row_count = row_count;
    if v_row_count = 0 then
        perform public._rls_test_assert('T09_staff_cannot_delete_medicines', 'pass', null);
    else
        perform public._rls_test_assert('T09_staff_cannot_delete_medicines', 'fail', format('staff deleted %s row(s)', v_row_count));
    end if;
exception
    when insufficient_privilege then
        perform public._rls_test_assert('T09_staff_cannot_delete_medicines', 'pass', null);
    when others then
        perform public._rls_test_assert('T09_staff_cannot_delete_medicines', 'fail', format('Unexpected SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- ============================================
-- T11: Active staff can insert stock_records; updated_by auto-stamped
-- ============================================

do $$
declare
    v_staff_uid uuid := current_setting('test.staff_a_id')::uuid;
    v_med_id uuid := current_setting('test.medicine_id')::uuid;
    v_tag text := current_setting('test.run_tag');
    v_stamped uuid;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values (v_med_id, 10, 'B1-' || v_tag, '2028-12-31')
    returning updated_by into v_stamped;

    if v_stamped = v_staff_uid then
        perform public._rls_test_assert('T11_staff_insert_stock_record', 'pass', null);
    else
        perform public._rls_test_assert('T11_staff_insert_stock_record', 'fail', format('updated_by=%s, expected %s', v_stamped, v_staff_uid));
    end if;
exception when others then
    perform public._rls_test_assert('T11_staff_insert_stock_record', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- ============================================
-- T12: Active staff cannot spoof updated_by on stock_records
-- ============================================

do $$
declare
    v_staff_uid uuid := current_setting('test.staff_a_id')::uuid;
    v_owner_uid uuid := current_setting('test.owner_a_id')::uuid;
    v_med_id uuid := current_setting('test.medicine_id')::uuid;
    v_tag text := current_setting('test.run_tag');
    v_stamped uuid;
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date, updated_by)
    values (v_med_id, 5, 'B2-' || v_tag, '2028-12-31', v_owner_uid)
    returning updated_by into v_stamped;

    if v_stamped = v_staff_uid then
        perform public._rls_test_assert('T12_staff_cannot_spoof_updated_by', 'pass', null);
    else
        perform public._rls_test_assert('T12_staff_cannot_spoof_updated_by', 'fail', format('updated_by=%s (spoofed or wrong), expected %s', v_stamped, v_staff_uid));
    end if;
exception when others then
    perform public._rls_test_assert('T12_staff_cannot_spoof_updated_by', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- ============================================
-- T14: Staff can insert & update own stock_import_history; imported_by preserved
-- ============================================

do $$
declare
    v_staff_uid uuid := current_setting('test.staff_a_id')::uuid;
    v_owner_uid uuid := current_setting('test.owner_a_id')::uuid;
    v_import_id uuid := current_setting('test.staff_import_id')::uuid;
    v_tag text := current_setting('test.run_tag');
    v_inserted_by uuid;
    v_final_by uuid;
    v_row_count integer;
begin
    insert into admin.stock_import_history (id, imported_by, file_name, rows_total, rows_imported, status)
    values (v_import_id, v_owner_uid, 'staff-' || v_tag || '.csv', 10, 0, 'pending')
    returning imported_by into v_inserted_by;

    if v_inserted_by <> v_staff_uid then
        perform public._rls_test_assert('T14_staff_import_history_own_and_preserve', 'fail', format('INSERT imported_by=%s, expected %s', v_inserted_by, v_staff_uid));
        return;
    end if;

    update admin.stock_import_history
    set status = 'completed', rows_imported = 10, imported_by = v_owner_uid, completed_at = now()
    where id = v_import_id
    returning imported_by into v_final_by;
    get diagnostics v_row_count = row_count;

    if v_row_count = 1 and v_final_by = v_staff_uid then
        perform public._rls_test_assert('T14_staff_import_history_own_and_preserve', 'pass', null);
    else
        perform public._rls_test_assert('T14_staff_import_history_own_and_preserve', 'fail', format('updated=%s final imported_by=%s expected %s', v_row_count, v_final_by, v_staff_uid));
    end if;
exception when others then
    perform public._rls_test_assert('T14_staff_import_history_own_and_preserve', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

reset role;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', '', false);
select set_config('request.jwt.claim.role', '', false);

-- ============================================
-- T13: Inactive staff account denied write (42501)
-- ============================================

set role authenticated;
select set_config(
    'request.jwt.claims',
    json_build_object('sub', current_setting('test.staff_inactive_id'), 'role', 'authenticated', 'aud', 'authenticated')::text,
    false
);
select set_config('request.jwt.claim.sub', current_setting('test.staff_inactive_id'), false);
select set_config('request.jwt.claim.role', 'authenticated', false);

do $$
declare
    v_med_id uuid := current_setting('test.medicine_id')::uuid;
    v_tag text := current_setting('test.run_tag');
begin
    insert into admin.stock_records (medicine_id, quantity_on_hand, batch_number, expiry_date)
    values (v_med_id, 1, 'B-INACT-' || v_tag, '2028-12-31');
    perform public._rls_test_assert('T13_inactive_staff_denied_write', 'fail', 'inactive staff was allowed to insert stock_records');
exception
    when insufficient_privilege then
        perform public._rls_test_assert('T13_inactive_staff_denied_write', 'pass', null);
    when others then
        perform public._rls_test_assert('T13_inactive_staff_denied_write', 'fail', format('Unexpected SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

reset role;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', '', false);
select set_config('request.jwt.claim.role', '', false);

-- ============================================
-- Owner tests (T07, T10, T15 setup, T16, T20)
-- ============================================

set role authenticated;
select set_config(
    'request.jwt.claims',
    json_build_object('sub', current_setting('test.owner_a_id'), 'role', 'authenticated', 'aud', 'authenticated')::text,
    false
);
select set_config('request.jwt.claim.sub', current_setting('test.owner_a_id'), false);
select set_config('request.jwt.claim.role', 'authenticated', false);

-- T07: Owner can read all profiles (and fixture profiles are visible)
do $$
declare
    v_fixture_cnt bigint;
begin
    select count(*) into v_fixture_cnt
    from admin.profiles
    where id in (
        current_setting('test.owner_a_id')::uuid,
        current_setting('test.staff_a_id')::uuid,
        current_setting('test.staff_inactive_id')::uuid
    );
    if v_fixture_cnt = 3 then
        perform public._rls_test_assert('T07_owner_read_all_profiles', 'pass', null);
    else
        perform public._rls_test_assert('T07_owner_read_all_profiles', 'fail', format('visible fixture profiles=%s, expected 3', v_fixture_cnt));
    end if;
exception when others then
    perform public._rls_test_assert('T07_owner_read_all_profiles', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- T20: No RLS recursion on admin.profiles
do $$
declare
    v_cnt bigint;
begin
    select count(*) into v_cnt from admin.profiles;
    perform public._rls_test_assert('T20_no_rls_recursion', 'pass', null);
exception when others then
    perform public._rls_test_assert('T20_no_rls_recursion', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- T10: Owner can delete medicines
do $$
declare
    v_med_del uuid := current_setting('test.medicine_delete_id')::uuid;
    v_row_count integer;
begin
    delete from public_info.medicines where id = v_med_del;
    get diagnostics v_row_count = row_count;
    if v_row_count = 1 then
        perform public._rls_test_assert('T10_owner_delete_medicines', 'pass', null);
    else
        perform public._rls_test_assert('T10_owner_delete_medicines', 'fail', format('deleted %s row(s), expected 1', v_row_count));
    end if;
exception when others then
    perform public._rls_test_assert('T10_owner_delete_medicines', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- T16: Owner can update admin.licence_documents (no missing updated_at crash)
do $$
declare
    v_doc_id uuid := current_setting('test.licence_doc_id')::uuid;
    v_tag text := current_setting('test.run_tag');
    v_row_count integer;
begin
    update admin.licence_documents
    set document_url = 'https://example.invalid/rls-updated-' || v_tag || '.pdf'
    where id = v_doc_id;
    get diagnostics v_row_count = row_count;
    if v_row_count = 1 then
        perform public._rls_test_assert('T16_owner_update_licence_document', 'pass', null);
    else
        perform public._rls_test_assert('T16_owner_update_licence_document', 'fail', format('updated %s row(s), expected 1', v_row_count));
    end if;
exception when others then
    perform public._rls_test_assert('T16_owner_update_licence_document', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- Seed owner import row and verify owner can update staff's import row (part of T15)
do $$
declare
    v_owner_import_id uuid := current_setting('test.owner_import_id')::uuid;
    v_staff_import_id uuid := current_setting('test.staff_import_id')::uuid;
    v_tag text := current_setting('test.run_tag');
    v_row_count integer;
begin
    insert into admin.stock_import_history (id, file_name, rows_total, rows_imported, status)
    values (v_owner_import_id, 'owner-' || v_tag || '.csv', 5, 5, 'completed');

    update admin.stock_import_history
    set status = 'partial'
    where id = v_staff_import_id;
    get diagnostics v_row_count = row_count;

    if v_row_count <> 1 then
        perform public._rls_test_assert('T15_staff_import_history_isolation', 'fail', format('owner updated %s staff import rows, expected 1', v_row_count));
    end if;
exception when others then
    perform public._rls_test_assert('T15_staff_import_history_isolation', 'fail', format('Owner setup/update failed SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

reset role;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', '', false);
select set_config('request.jwt.claim.role', '', false);

-- T15 (staff verification): staff cannot SELECT or UPDATE owner's import row
set role authenticated;
select set_config(
    'request.jwt.claims',
    json_build_object('sub', current_setting('test.staff_a_id'), 'role', 'authenticated', 'aud', 'authenticated')::text,
    false
);
select set_config('request.jwt.claim.sub', current_setting('test.staff_a_id'), false);
select set_config('request.jwt.claim.role', 'authenticated', false);

do $$
declare
    v_owner_import_id uuid := current_setting('test.owner_import_id')::uuid;
    v_visible bigint;
    v_row_count integer;
    v_prev_status text;
begin
    select status into v_prev_status from pg_temp.rls_test_results where test_name = 'T15_staff_import_history_isolation';
    if v_prev_status = 'fail' then
        return;
    end if;

    select count(*) into v_visible from admin.stock_import_history where id = v_owner_import_id;
    update admin.stock_import_history set status = 'failed' where id = v_owner_import_id;
    get diagnostics v_row_count = row_count;

    if v_visible = 0 and v_row_count = 0 then
        perform public._rls_test_assert('T15_staff_import_history_isolation', 'pass', null);
    else
        perform public._rls_test_assert('T15_staff_import_history_isolation', 'fail', format('staff saw=%s updated=%s on owner row (expected 0 and 0)', v_visible, v_row_count));
    end if;
exception when others then
    perform public._rls_test_assert('T15_staff_import_history_isolation', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

reset role;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', '', false);
select set_config('request.jwt.claim.role', '', false);

-- ============================================
-- T17a-c: Isolated 1-owner last-owner protection tests
-- (Executed ONLY when no pre-existing active owners exist.)
-- ============================================

set role authenticated;
select set_config(
    'request.jwt.claims',
    json_build_object('sub', current_setting('test.owner_a_id'), 'role', 'authenticated', 'aud', 'authenticated')::text,
    false
);
select set_config('request.jwt.claim.sub', current_setting('test.owner_a_id'), false);
select set_config('request.jwt.claim.role', 'authenticated', false);

do $$
declare
    v_preexisting integer := current_setting('test.preexisting_active_owners')::integer;
    v_owner_a uuid := current_setting('test.owner_a_id')::uuid;
begin
    if v_preexisting > 0 then
        perform public._rls_test_assert('T17a_last_owner_delete_blocked', 'skip', format('%s pre-existing active owner(s) present', v_preexisting));
        return;
    end if;

    delete from admin.profiles where id = v_owner_a;
    perform public._rls_test_assert('T17a_last_owner_delete_blocked', 'fail', 'last active owner deletion succeeded');
exception
    when raise_exception then
        if sqlerrm ilike '%last active owner%' then
            perform public._rls_test_assert('T17a_last_owner_delete_blocked', 'pass', null);
        else
            perform public._rls_test_assert('T17a_last_owner_delete_blocked', 'fail', format('Unexpected P0001 message: %s', sqlerrm));
        end if;
    when others then
        perform public._rls_test_assert('T17a_last_owner_delete_blocked', 'fail', format('Unexpected SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

do $$
declare
    v_preexisting integer := current_setting('test.preexisting_active_owners')::integer;
    v_owner_a uuid := current_setting('test.owner_a_id')::uuid;
begin
    if v_preexisting > 0 then
        perform public._rls_test_assert('T17b_last_owner_demote_blocked', 'skip', format('%s pre-existing active owner(s) present', v_preexisting));
        return;
    end if;

    update admin.profiles set role = 'staff' where id = v_owner_a;
    perform public._rls_test_assert('T17b_last_owner_demote_blocked', 'fail', 'last active owner demotion succeeded');
exception
    when raise_exception then
        if sqlerrm ilike '%last active owner%' then
            perform public._rls_test_assert('T17b_last_owner_demote_blocked', 'pass', null);
        else
            perform public._rls_test_assert('T17b_last_owner_demote_blocked', 'fail', format('Unexpected P0001 message: %s', sqlerrm));
        end if;
    when others then
        perform public._rls_test_assert('T17b_last_owner_demote_blocked', 'fail', format('Unexpected SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

do $$
declare
    v_preexisting integer := current_setting('test.preexisting_active_owners')::integer;
    v_owner_a uuid := current_setting('test.owner_a_id')::uuid;
begin
    if v_preexisting > 0 then
        perform public._rls_test_assert('T17c_last_owner_deactivate_blocked', 'skip', format('%s pre-existing active owner(s) present', v_preexisting));
        return;
    end if;

    update admin.profiles set is_active = false where id = v_owner_a;
    perform public._rls_test_assert('T17c_last_owner_deactivate_blocked', 'fail', 'last active owner deactivation succeeded');
exception
    when raise_exception then
        if sqlerrm ilike '%last active owner%' then
            perform public._rls_test_assert('T17c_last_owner_deactivate_blocked', 'pass', null);
        else
            perform public._rls_test_assert('T17c_last_owner_deactivate_blocked', 'fail', format('Unexpected P0001 message: %s', sqlerrm));
        end if;
    when others then
        perform public._rls_test_assert('T17c_last_owner_deactivate_blocked', 'fail', format('Unexpected SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

reset role;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', '', false);
select set_config('request.jwt.claim.role', '', false);

-- ============================================
-- Enter 2-owner state by creating owner_b (as postgres)
-- ============================================

do $$
declare
    v_tag text := current_setting('test.run_tag');
    v_dummy_hash text := '$2a$06$rlsTestPlaceholderHashDoNotUseInProduction00000000000';
    v_owner_b uuid := current_setting('test.owner_b_id')::uuid;
begin
    insert into auth.users (id, email, encrypted_password, raw_user_meta_data, created_at, updated_at)
    values (v_owner_b, 'owner-b-' || v_tag || '@example.invalid', v_dummy_hash, '{"full_name":"RLS Owner B"}'::jsonb, now(), now());

    update admin.profiles set full_name = 'RLS Owner B', role = 'owner', is_active = true where id = v_owner_b;
end $$;

-- ============================================
-- T18 & T19: Non-last-owner demotion and deletion (2-owner state)
-- ============================================

set role authenticated;
select set_config(
    'request.jwt.claims',
    json_build_object('sub', current_setting('test.owner_a_id'), 'role', 'authenticated', 'aud', 'authenticated')::text,
    false
);
select set_config('request.jwt.claim.sub', current_setting('test.owner_a_id'), false);
select set_config('request.jwt.claim.role', 'authenticated', false);

-- T18: Demote owner_b to staff (owner_a remains active)
do $$
declare
    v_owner_b uuid := current_setting('test.owner_b_id')::uuid;
    v_row_count integer;
begin
    update admin.profiles set role = 'staff' where id = v_owner_b;
    get diagnostics v_row_count = row_count;
    if v_row_count = 1 then
        perform public._rls_test_assert('T18_non_last_owner_demote_allowed', 'pass', null);
    else
        perform public._rls_test_assert('T18_non_last_owner_demote_allowed', 'fail', format('updated %s row(s), expected 1', v_row_count));
    end if;
exception when others then
    perform public._rls_test_assert('T18_non_last_owner_demote_allowed', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

reset role;

-- Restore owner_b to active owner before deletion test
update admin.profiles set role = 'owner', is_active = true where id = current_setting('test.owner_b_id')::uuid;

set role authenticated;

-- T19: Delete owner_b while owner_a remains active
do $$
declare
    v_owner_b uuid := current_setting('test.owner_b_id')::uuid;
    v_row_count integer;
begin
    delete from admin.profiles where id = v_owner_b;
    get diagnostics v_row_count = row_count;
    if v_row_count = 1 then
        perform public._rls_test_assert('T19_non_last_owner_delete_allowed', 'pass', null);
    else
        perform public._rls_test_assert('T19_non_last_owner_delete_allowed', 'fail', format('deleted %s row(s), expected 1', v_row_count));
    end if;
exception when others then
    perform public._rls_test_assert('T19_non_last_owner_delete_allowed', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

reset role;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', '', false);
select set_config('request.jwt.claim.role', '', false);

-- ============================================
-- T21: Signup trigger creates active staff profile on FRESH auth.users insert
-- ============================================

do $$
declare
    v_tag text := current_setting('test.run_tag');
    v_dummy_hash text := '$2a$06$rlsTestPlaceholderHashDoNotUseInProduction00000000000';
    v_signup_uid uuid := current_setting('test.signup_uid_id')::uuid;
    v_role text;
    v_active boolean;
begin
    -- Deliberately NOT inserted in fixture setup; metadata attempts role='owner'
    insert into auth.users (id, email, encrypted_password, raw_user_meta_data, created_at, updated_at)
    values (
        v_signup_uid,
        'signup-' || v_tag || '@example.invalid',
        v_dummy_hash,
        '{"full_name":"Fresh Signup User","role":"owner"}'::jsonb,
        now(),
        now()
    );

    select role, is_active into v_role, v_active
    from admin.profiles
    where id = v_signup_uid;

    if found and v_role = 'staff' and v_active is true then
        perform public._rls_test_assert('T21_signup_trigger_creates_staff', 'pass', null);
    else
        perform public._rls_test_assert('T21_signup_trigger_creates_staff', 'fail', format('found=%s role=%s is_active=%s', found, v_role, v_active));
    end if;
exception when others then
    perform public._rls_test_assert('T21_signup_trigger_creates_staff', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- ============================================
-- T22: SECURITY DEFINER function EXECUTE privilege audit
-- ============================================

do $$
declare
    v_bad text[] := array[]::text[];
begin
    -- Helpers MUST be executable by authenticated
    if not has_function_privilege('authenticated', 'public.current_user_role()', 'EXECUTE') then
        v_bad := array_append(v_bad, 'public.current_user_role() missing EXECUTE for authenticated');
    end if;
    if not has_function_privilege('authenticated', 'public.current_user_is_active()', 'EXECUTE') then
        v_bad := array_append(v_bad, 'public.current_user_is_active() missing EXECUTE for authenticated');
    end if;

    -- Trigger-only functions must NOT be executable by authenticated or anon
    if has_function_privilege('authenticated', 'admin.set_updated_at()', 'EXECUTE')
       or has_function_privilege('anon', 'admin.set_updated_at()', 'EXECUTE') then
        v_bad := array_append(v_bad, 'admin.set_updated_at() should not grant EXECUTE to anon/authenticated');
    end if;
    if has_function_privilege('authenticated', 'admin.stamp_updated_by()', 'EXECUTE')
       or has_function_privilege('anon', 'admin.stamp_updated_by()', 'EXECUTE') then
        v_bad := array_append(v_bad, 'admin.stamp_updated_by() should not grant EXECUTE to anon/authenticated');
    end if;
    if has_function_privilege('authenticated', 'admin.stamp_imported_by()', 'EXECUTE')
       or has_function_privilege('anon', 'admin.stamp_imported_by()', 'EXECUTE') then
        v_bad := array_append(v_bad, 'admin.stamp_imported_by() should not grant EXECUTE to anon/authenticated');
    end if;
    if has_function_privilege('authenticated', 'admin.protect_last_owner()', 'EXECUTE')
       or has_function_privilege('anon', 'admin.protect_last_owner()', 'EXECUTE') then
        v_bad := array_append(v_bad, 'admin.protect_last_owner() should not grant EXECUTE to anon/authenticated');
    end if;
    if has_function_privilege('authenticated', 'public.handle_new_user()', 'EXECUTE')
       or has_function_privilege('anon', 'public.handle_new_user()', 'EXECUTE') then
        v_bad := array_append(v_bad, 'public.handle_new_user() should not grant EXECUTE to anon/authenticated');
    end if;

    if array_length(v_bad, 1) is null then
        perform public._rls_test_assert('T22_trigger_functions_no_auth_execute', 'pass', null);
    else
        perform public._rls_test_assert('T22_trigger_functions_no_auth_execute', 'fail', array_to_string(v_bad, '; '));
    end if;
exception when others then
    perform public._rls_test_assert('T22_trigger_functions_no_auth_execute', 'fail', format('SQLSTATE=%s: %s', sqlstate, sqlerrm));
end $$;

-- ============================================
-- T23: Static source check for advisory lock in protect_last_owner()
-- NOTE: This does NOT test multi-session concurrency. See bottom of file
-- for the required manual two-session concurrency test procedure.
-- ============================================

do $$
declare
    v_cnt bigint;
begin
    select count(*) into v_cnt
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'admin'
      and p.proname = 'protect_last_owner'
      and p.prosrc like '%pg_advisory_xact_lock%';

    if v_cnt = 1 then
        perform public._rls_test_assert('T23_protect_last_owner_has_advisory_lock', 'pass', null);
    else
        perform public._rls_test_assert('T23_protect_last_owner_has_advisory_lock', 'fail', format('matching function count=%s, expected 1', v_cnt));
    end if;
end $$;

-- ============================================
-- Cleanup: delete ONLY rows created by this run (as postgres)
-- ============================================

do $$
declare
    v_med_id uuid := current_setting('test.medicine_id')::uuid;
    v_med_del uuid := current_setting('test.medicine_delete_id')::uuid;
    v_staff_import uuid := current_setting('test.staff_import_id')::uuid;
    v_owner_import uuid := current_setting('test.owner_import_id')::uuid;
    v_licence_doc uuid := current_setting('test.licence_doc_id')::uuid;
    v_licence uuid := current_setting('test.licence_id')::uuid;
    v_pharmacy uuid := current_setting('test.pharmacy_id')::uuid;
    v_uids uuid[] := array[
        current_setting('test.owner_a_id')::uuid,
        current_setting('test.owner_b_id')::uuid,
        current_setting('test.staff_a_id')::uuid,
        current_setting('test.staff_inactive_id')::uuid,
        current_setting('test.signup_uid_id')::uuid
    ];
begin
    delete from admin.stock_import_history where id in (v_staff_import, v_owner_import);
    delete from admin.stock_records where medicine_id in (v_med_id, v_med_del);
    delete from admin.licence_documents where id = v_licence_doc;
    delete from public_info.drug_licences where id = v_licence;
    delete from public_info.pharmacies where id = v_pharmacy;
    delete from public_info.medicines where id in (v_med_id, v_med_del);
    -- Delete auth.users rows first (cascades to admin.profiles)
    -- If test DB had 0 pre-existing owners, owner_a is the last owner here;
    -- temporarily disable trigger only for test fixture teardown when safe.
    if current_setting('test.preexisting_active_owners')::integer = 0 then
        alter table admin.profiles disable trigger protect_last_owner;
        delete from auth.users where id = any(v_uids);
        alter table admin.profiles enable trigger protect_last_owner;
    else
        delete from auth.users where id = any(v_uids);
    end if;
end $$;

-- ============================================
-- Summary + remove temporary test helper function
-- ============================================

do $$
declare
    v_passed integer;
    v_failed integer;
    v_skipped integer;
    r record;
begin
    select count(*) into v_passed from pg_temp.rls_test_results where status = 'pass';
    select count(*) into v_failed from pg_temp.rls_test_results where status = 'fail';
    select count(*) into v_skipped from pg_temp.rls_test_results where status = 'skip';

    raise notice '';
    raise notice '========================================';
    raise notice 'TEST SUMMARY: % passed, % failed, % skipped', v_passed, v_failed, v_skipped;
    raise notice '========================================';

    for r in select test_name, detail from pg_temp.rls_test_results where status = 'skip' order by test_name loop
        raise notice 'SKIP: % — %', r.test_name, coalesce(r.detail, '');
    end loop;

    for r in select test_name, detail from pg_temp.rls_test_results where status = 'fail' order by test_name loop
        raise notice 'FAIL: % — %', r.test_name, coalesce(r.detail, '');
    end loop;

    -- Always remove the temporary helper function from public before exiting
    drop function if exists public._rls_test_assert(text, text, text);

    if v_failed > 0 then
        raise exception '% RLS validation test(s) failed', v_failed;
    end if;
end $$;

-- ============================================
-- Manual Two-Session Concurrency Test Procedure (NOT executed by this script)
-- ============================================
-- Requires two separate psql sessions connected to a disposable DB with exactly
-- two active owners (owner_a and owner_b):
--
--   Session 1:
--     BEGIN;
--     UPDATE admin.profiles SET role = 'staff' WHERE id = '<owner_a_id>';
--     -- (do NOT commit yet)
--
--   Session 2 (simultaneously):
--     BEGIN;
--     UPDATE admin.profiles SET role = 'staff' WHERE id = '<owner_b_id>';
--     -- Session 2 MUST block on pg_advisory_xact_lock(987654321).
--
--   Session 1:
--     COMMIT;
--
--   Expected result in Session 2:
--     Unblocks and FAILS with P0001:
--     'Cannot demote or deactivate the last active owner. Promote another user to owner first.'
--
--   Verify afterward:
--     SELECT count(*) FROM admin.profiles WHERE role = 'owner' AND is_active; -- MUST be 1.
