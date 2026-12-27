-- Phase 3.1 database schema — Pharmacy website (reusable per-client template)
--
-- This migration is designed to be applied ONCE to each client's Supabase project
-- via the Supabase SQL Editor. It is NOT repeatable: do not apply it twice to the
-- same project. Review docs/architecture.md and docs/rls-setup-and-client-deployment.md
-- before applying.
--
-- Architecture:
--   public_info schema: publicly readable pharmacy data
--   admin schema:       staff-only data (profiles, stock, imports, documents)
--
-- Security:
--   RLS enabled on every table.
--   Base table privileges granted via GRANT statements (RLS is the authz boundary).
--   SECURITY DEFINER helper functions with explicit search_path.
--   Last-owner protection trigger (returns OLD/NEW correctly).
--   Auto-stamp triggers for updated_by and imported_by.
--   No purchase-rate or selling-price fields anywhere.
--   One Supabase project per pharmacy client.
--   Suitable for reuse across multiple client deployments.

-- ============================================
-- Schema separation
-- ============================================
create schema if not exists public_info;
create schema if not exists admin;

-- ============================================
-- 1. Pharmacy information (publicly readable)
-- All placeholder values until supplied by the client.
-- ============================================
create table public_info.pharmacies (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    address text not null,
    city text not null default 'Lucknow',
    state text not null default 'Uttar Pradesh',
    pincode text not null,
    phone text not null,
    email text,
    opening_hours jsonb not null default '{}'::jsonb,
    google_maps_place_id text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

-- ============================================
-- 2. Drug licences
-- Licence number, type, issuing authority and dates: public.
-- Scanned document URLs: staff-only (admin.licence_documents).
-- ============================================
create table public_info.drug_licences (
    id uuid primary key default gen_random_uuid(),
    pharmacy_id uuid not null references public_info.pharmacies(id) on delete cascade,
    licence_number text not null,
    licence_type text not null,
    issuing_authority text not null,
    issue_date date,
    valid_upto date,
    is_active boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (pharmacy_id, licence_number)
);

-- ============================================
-- 3. Pharmacist profiles
-- Name, registration number, photograph URL: public.
-- Contact details: staff-only (admin.pharmacist_contacts).
-- ============================================
create table public_info.pharmacist_profiles (
    id uuid primary key default gen_random_uuid(),
    pharmacy_id uuid not null references public_info.pharmacies(id) on delete cascade,
    full_name text not null,
    registration_number text not null,
    photo_url text,
    qualification text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (pharmacy_id, registration_number)
);

-- ============================================
-- 4. Medicines (public stock fields)
-- Public fields: name, salt, company, pack_size, stock_status.
-- Quantity, batch number and expiry live in admin.stock_records.
-- No purchase-rate or selling-price field anywhere.
-- ============================================
create table public_info.medicines (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    salt text not null,
    company text not null,
    pack_size text not null,
    stock_status text not null default 'out_of_stock'
        check (stock_status in ('in_stock','low_stock','out_of_stock')),
    last_stocked_at timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (name, salt, company, pack_size)
);

-- ============================================
-- admin schema: staff-only tables
-- ============================================

-- 5. User profiles (extends Supabase Auth users)
create table admin.profiles (
    id uuid primary key references auth.users(id) on delete cascade,
    full_name text not null,
    role text not null check (role in ('owner','staff')),
    is_active boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

-- 6. Pharmacist contact details (private, staff-only)
create table admin.pharmacist_contacts (
    id uuid primary key default gen_random_uuid(),
    pharmacist_profile_id uuid not null references public_info.pharmacist_profiles(id) on delete cascade,
    phone text,
    email text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (pharmacist_profile_id)
);

-- 7. Drug licence documents (private, staff-only)
create table admin.licence_documents (
    id uuid primary key default gen_random_uuid(),
    drug_licence_id uuid not null references public_info.drug_licences(id) on delete cascade,
    document_url text not null,
    uploaded_at timestamptz not null default now()
);

-- 8. Stock records (private, staff-only)
-- updated_by is auto-stamped by trigger; callers cannot spoof it.
create table admin.stock_records (
    id uuid primary key default gen_random_uuid(),
    medicine_id uuid not null references public_info.medicines(id) on delete cascade,
    quantity_on_hand integer not null default 0 check (quantity_on_hand >= 0),
    batch_number text,
    expiry_date date,
    updated_at timestamptz not null default now(),
    updated_by uuid not null references admin.profiles(id)
);

-- 9. Stock import history (private, staff-only)
-- imported_by is auto-stamped by trigger; callers cannot spoof it.
create table admin.stock_import_history (
    id uuid primary key default gen_random_uuid(),
    imported_by uuid not null references admin.profiles(id),
    file_name text not null,
    rows_total integer not null,
    rows_imported integer not null default 0,
    status text not null default 'pending'
        check (status in ('pending','completed','failed','partial')),
    error_log text,
    created_at timestamptz not null default now(),
    completed_at timestamptz
);

-- ============================================
-- SECURITY DEFINER helper functions
-- Explicit search_path prevents search_path injection attacks.
-- These functions bypass RLS on admin.profiles so policies can call them
-- without causing infinite recursion.
-- ============================================

-- Returns the authenticated user's role ('owner' or 'staff') or NULL if no profile exists.
create or replace function public.current_user_role()
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    r text;
begin
    select p.role into r
    from admin.profiles p
    where p.id = auth.uid();
    return r;
end;
$$;

-- Returns true if the authenticated user's profile is active.
create or replace function public.current_user_is_active()
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    a boolean;
begin
    select p.is_active into a
    from admin.profiles p
    where p.id = auth.uid();
    return a;
end;
$$;

-- Maintains updated_at on every table.
create or replace function admin.set_updated_at()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    new.updated_at = now();
    return new;
end;
$$;

-- Auto-stamps updated_by = auth.uid() on stock_records INSERT/UPDATE.
-- Prevents callers from spoofing another user's ID.
create or replace function admin.stamp_updated_by()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    new.updated_by = auth.uid();
    return new;
end;
$$;

-- Auto-stamps imported_by = auth.uid() on stock_import_history INSERT.
-- Preserves original imported_by on UPDATE so callers (including owners)
-- cannot spoof or reassign ownership of existing import records.
create or replace function admin.stamp_imported_by()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    if tg_op = 'INSERT' then
        new.imported_by = auth.uid();
    elsif tg_op = 'UPDATE' then
        new.imported_by = old.imported_by;
    end if;
    return new;
end;
$$;

-- Prevents deleting, demoting, or deactivating the last active owner.
-- Returns OLD for DELETE when allowed, NEW for UPDATE when allowed.
-- Raises an exception when the operation would leave zero active owners.
-- Uses pg_advisory_xact_lock to serialize concurrent owner-removal operations
-- so that two concurrent demotions cannot both observe owner_count > 0 and
-- both succeed, leaving zero active owners.
create or replace function admin.protect_last_owner()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    owner_count integer;
begin
    -- Serialize concurrent owner-removal operations at transaction level.
    -- The lock key is derived from a fixed integer so all owner removals
    -- contend on the same lock.
    perform pg_advisory_xact_lock(987654321);

    if tg_op = 'DELETE' then
        select count(*) into owner_count
        from admin.profiles
        where role = 'owner' and is_active and id <> old.id;
        if owner_count = 0 then
            raise exception 'Cannot delete the last active owner. Promote another user to owner first.';
        end if;
        return old;
    end if;

    if tg_op = 'UPDATE' then
        if (old.role = 'owner' and new.role <> 'owner')
           or (old.role = 'owner' and new.is_active = false) then
            select count(*) into owner_count
            from admin.profiles
            where role = 'owner' and is_active and id <> old.id;
            if owner_count = 0 then
                raise exception 'Cannot demote or deactivate the last active owner. Promote another user to owner first.';
            end if;
        end if;
        return new;
    end if;

    return null;
end;
$$;

-- Signup function: create an admin.profiles row for new Supabase Auth users.
-- SECURITY DEFINER so it can INSERT into admin.profiles even though the signing-up
-- user has no RLS write privilege on that table.
-- Role is hardcoded to 'staff'; raw_user_meta_data is never trusted for role.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    insert into admin.profiles (id, full_name, role, is_active)
    values (
        new.id,
        coalesce(new.raw_user_meta_data->>'full_name', new.email, 'New User'),
        'staff',
        true
    );
    return new;
end;
$$;

-- ============================================
-- Triggers (repeatable: DROP IF EXISTS before CREATE)
-- ============================================

-- updated_at triggers ONLY on tables that actually contain an updated_at column.
-- Excluded (no updated_at column): admin.licence_documents, admin.stock_import_history.
do $$
declare
    t record;
begin
    for t in (
        select tbl.schemaname, tbl.tablename
        from pg_tables tbl
        where tbl.schemaname in ('public_info','admin')
          and exists (
              select 1
              from information_schema.columns col
              where col.table_schema = tbl.schemaname
                and col.table_name = tbl.tablename
                and col.column_name = 'updated_at'
          )
        order by tbl.schemaname, tbl.tablename
    ) loop
        execute format(
            'drop trigger if exists set_updated_at_%I_%I on %I.%I;
             create trigger set_updated_at_%I_%I
             before update on %I.%I
             for each row
             execute function admin.set_updated_at()',
            t.schemaname, t.tablename, t.schemaname, t.tablename,
            t.schemaname, t.tablename, t.schemaname, t.tablename
        );
    end loop;
end
$$;

-- Auto-stamp updated_by on stock_records
drop trigger if exists stamp_updated_by on admin.stock_records;
create trigger stamp_updated_by
    before insert or update on admin.stock_records
    for each row
    execute function admin.stamp_updated_by();

-- Auto-stamp imported_by on stock_import_history
drop trigger if exists stamp_imported_by on admin.stock_import_history;
create trigger stamp_imported_by
    before insert or update on admin.stock_import_history
    for each row
    execute function admin.stamp_imported_by();

-- Last-owner protection: before DELETE or UPDATE on admin.profiles
drop trigger if exists protect_last_owner on admin.profiles;
create trigger protect_last_owner
    before delete or update on admin.profiles
    for each row
    execute function admin.protect_last_owner();

-- Signup trigger: create profile row when a user signs up via Supabase Auth
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
    after insert on auth.users
    for each row
    execute procedure public.handle_new_user();

-- ============================================
-- Row Level Security: enabled on every exposed table
-- ============================================
alter table public_info.pharmacies enable row level security;
alter table public_info.drug_licences enable row level security;
alter table public_info.pharmacist_profiles enable row level security;
alter table public_info.medicines enable row level security;
alter table admin.profiles enable row level security;
alter table admin.pharmacist_contacts enable row level security;
alter table admin.licence_documents enable row level security;
alter table admin.stock_records enable row level security;
alter table admin.stock_import_history enable row level security;

-- ============================================
-- Base table privileges
-- RLS restricts rows; GRANTs enable base table access.
-- anon: public_info schema, SELECT only. No admin schema access.
-- authenticated: both schemas, SELECT on all; INSERT/UPDATE/DELETE on admin tables
--                where owner/staff RLS policies further restrict rows.
-- ============================================
grant usage on schema public_info to anon, authenticated;
grant usage on schema admin to authenticated;

grant select on all tables in schema public_info to anon, authenticated;
grant insert, update, delete on all tables in schema public_info to authenticated;

grant select on admin.profiles to authenticated;
grant insert, update, delete on admin.profiles to authenticated;

grant select, insert, update, delete on admin.stock_records to authenticated;
grant select, insert, update, delete on admin.stock_import_history to authenticated;
grant select, insert, update, delete on admin.pharmacist_contacts to authenticated;
grant select, insert, update, delete on admin.licence_documents to authenticated;

-- ============================================
-- SECURITY DEFINER function execution permissions
-- Revoke PUBLIC from all functions.
-- Grant EXECUTE to authenticated ONLY on RLS helper functions that policies
-- invoke directly. Trigger-only functions run via their triggers and do not
-- require direct EXECUTE grants to authenticated or anon roles.
-- ============================================
revoke execute on function public.current_user_role() from public, anon;
revoke execute on function public.current_user_is_active() from public, anon;
grant execute on function public.current_user_role() to authenticated;
grant execute on function public.current_user_is_active() to authenticated;

revoke execute on function admin.set_updated_at() from public, anon, authenticated;
revoke execute on function admin.stamp_updated_by() from public, anon, authenticated;
revoke execute on function admin.stamp_imported_by() from public, anon, authenticated;
revoke execute on function admin.protect_last_owner() from public, anon, authenticated;

revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- ============================================
-- RLS Policies
-- Each policy covers exactly one command type (SELECT / INSERT / UPDATE / DELETE).
-- No WITH CHECK on DELETE policies (PostgreSQL does not support it).
-- Policies on the same table are ORed together by PostgreSQL.
-- Profile-role checks use SECURITY DEFINER helpers (non-recursive).
-- ============================================

-- --- Public read: public_info tables (anonymous + authenticated) ---

create policy "Public can read pharmacies"
    on public_info.pharmacies
    for select
    to anon, authenticated
    using (true);

create policy "Public can read drug licences"
    on public_info.drug_licences
    for select
    to anon, authenticated
    using (true);

create policy "Public can read pharmacist profiles"
    on public_info.pharmacist_profiles
    for select
    to anon, authenticated
    using (true);

create policy "Public can read medicines"
    on public_info.medicines
    for select
    to anon, authenticated
    using (true);

-- --- Public_info writes: active owners only ---

create policy "Owners insert pharmacies"
    on public_info.pharmacies
    for insert
    to authenticated
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners update pharmacies"
    on public_info.pharmacies
    for update
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active())
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners delete pharmacies"
    on public_info.pharmacies
    for delete
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners insert drug licences"
    on public_info.drug_licences
    for insert
    to authenticated
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners update drug licences"
    on public_info.drug_licences
    for update
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active())
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners delete drug licences"
    on public_info.drug_licences
    for delete
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners insert pharmacist profiles"
    on public_info.pharmacist_profiles
    for insert
    to authenticated
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners update pharmacist profiles"
    on public_info.pharmacist_profiles
    for update
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active())
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners delete pharmacist profiles"
    on public_info.pharmacist_profiles
    for delete
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

-- --- Medicines: staff + owner can read (via public policy), create/update; owner-only delete ---

create policy "Staff and owners insert medicines"
    on public_info.medicines
    for insert
    to authenticated
    with check (public.current_user_role() in ('owner','staff') and public.current_user_is_active());

create policy "Staff and owners update medicines"
    on public_info.medicines
    for update
    to authenticated
    using (public.current_user_role() in ('owner','staff') and public.current_user_is_active())
    with check (public.current_user_role() in ('owner','staff') and public.current_user_is_active());

create policy "Owners delete medicines"
    on public_info.medicines
    for delete
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

-- --- admin.profiles ---
-- Staff can read their own profile. Owners can read all profiles.
-- Only owners can insert/update/delete profiles.
-- No staff write policy exists: staff cannot change their own role or another user's role.

create policy "Users read own profile"
    on admin.profiles
    for select
    to authenticated
    using (auth.uid() = id);

create policy "Owners read all profiles"
    on admin.profiles
    for select
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners insert profiles"
    on admin.profiles
    for insert
    to authenticated
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners update profiles"
    on admin.profiles
    for update
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active())
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners delete profiles"
    on admin.profiles
    for delete
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

-- --- admin.stock_records ---

create policy "Staff and owners read stock records"
    on admin.stock_records
    for select
    to authenticated
    using (public.current_user_role() in ('owner','staff') and public.current_user_is_active());

create policy "Staff and owners insert stock records"
    on admin.stock_records
    for insert
    to authenticated
    with check (public.current_user_role() in ('owner','staff') and public.current_user_is_active());

create policy "Staff and owners update stock records"
    on admin.stock_records
    for update
    to authenticated
    using (public.current_user_role() in ('owner','staff') and public.current_user_is_active())
    with check (public.current_user_role() in ('owner','staff') and public.current_user_is_active());

create policy "Owners delete stock records"
    on admin.stock_records
    for delete
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

-- --- admin.stock_import_history ---
-- Staff can read, insert, and update ONLY their own import-history records.
-- Owners can read, insert, update, and delete all import-history records.
-- imported_by is auto-stamped on INSERT and preserved (old.imported_by) on UPDATE.

create policy "Owners read all import history"
    on admin.stock_import_history
    for select
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Staff read own import history"
    on admin.stock_import_history
    for select
    to authenticated
    using (
        public.current_user_role() = 'staff'
        and public.current_user_is_active()
        and imported_by = auth.uid()
    );

create policy "Owners insert import history"
    on admin.stock_import_history
    for insert
    to authenticated
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Staff insert own import history"
    on admin.stock_import_history
    for insert
    to authenticated
    with check (
        public.current_user_role() = 'staff'
        and public.current_user_is_active()
        and imported_by = auth.uid()
    );

create policy "Owners update import history"
    on admin.stock_import_history
    for update
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active())
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Staff update own import history"
    on admin.stock_import_history
    for update
    to authenticated
    using (
        public.current_user_role() = 'staff'
        and public.current_user_is_active()
        and imported_by = auth.uid()
    )
    with check (
        public.current_user_role() = 'staff'
        and public.current_user_is_active()
        and imported_by = auth.uid()
    );

create policy "Owners delete import history"
    on admin.stock_import_history
    for delete
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

-- --- admin.pharmacist_contacts: staff read, owner manage ---

create policy "Staff and owners read pharmacist contacts"
    on admin.pharmacist_contacts
    for select
    to authenticated
    using (public.current_user_role() in ('owner','staff') and public.current_user_is_active());

create policy "Owners insert pharmacist contacts"
    on admin.pharmacist_contacts
    for insert
    to authenticated
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners update pharmacist contacts"
    on admin.pharmacist_contacts
    for update
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active())
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners delete pharmacist contacts"
    on admin.pharmacist_contacts
    for delete
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

-- --- admin.licence_documents: staff read, owner manage ---

create policy "Staff and owners read licence documents"
    on admin.licence_documents
    for select
    to authenticated
    using (public.current_user_role() in ('owner','staff') and public.current_user_is_active());

create policy "Owners insert licence documents"
    on admin.licence_documents
    for insert
    to authenticated
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners update licence documents"
    on admin.licence_documents
    for update
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active())
    with check (public.current_user_role() = 'owner' and public.current_user_is_active());

create policy "Owners delete licence documents"
    on admin.licence_documents
    for delete
    to authenticated
    using (public.current_user_role() = 'owner' and public.current_user_is_active());

-- ============================================
-- Notes
-- ============================================
-- 1. Frontend uses SUPABASE_ANON_KEY only; RLS mediates all access.
-- 2. SUPABASE_SERVICE_ROLE_KEY must never appear in frontend code.
-- 3. Anonymous users have no table privileges on admin schema and no write
--    policies on any table -> all writes denied.
-- 4. Client-side role checks are supplementary only; RLS is the enforcement boundary.
-- 5. Cross-schema foreign keys (admin -> public_info) work normally in PostgreSQL.
-- 6. Security-definer functions use explicit search_path to prevent injection.
-- 7. Last-owner protection trigger prevents deleting/demoting the only active owner.
--    Returns OLD for DELETE when allowed; NEW for UPDATE when allowed.
-- 8. Signup trigger creates profile with role 'staff' by default; first owner
--    must be promoted manually via SQL in the Supabase SQL Editor.
-- 9. Profile-role checks use SECURITY DEFINER helpers (public.current_user_role(),
--    public.current_user_is_active()) instead of direct subqueries on admin.profiles,
--    eliminating RLS recursion.
-- 10. Auto-stamp triggers (stamp_updated_by, stamp_imported_by) prevent callers
--     from spoofing another user's ID. imported_by is NOT changed on UPDATE.
-- 11. Migration is one-time: CREATE TABLE without IF NOT EXISTS, triggers use
--     DROP TRIGGER IF EXISTS before CREATE for repeatable trigger creation.
-- ============================================
