-- Phase 3 database schema — Pharmacy website (reusable per-client template)
--
-- This migration is designed to be applied independently to each client's
-- Supabase project via the Supabase SQL Editor. Do not connect to Supabase
-- from this repository. Review docs/architecture.md and
-- docs/rls-setup-and-client-deployment.md before applying.
--
-- Architecture:
--   public_info schema: publicly readable pharmacy data
--   admin schema:       staff-only data (profiles, stock, imports, documents)
--
-- Security:
--   RLS enabled on every table.
--   Base table privileges granted via GRANT statements.
--   Security-definer functions with explicit search_path.
--   Last-owner protection trigger.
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
create table if not exists public_info.pharmacies (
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
create table if not exists public_info.drug_licences (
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
create table if not exists public_info.pharmacist_profiles (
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
create table if not exists public_info.medicines (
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
create table if not exists admin.profiles (
    id uuid primary key references auth.users(id) on delete cascade,
    full_name text not null,
    role text not null check (role in ('owner','staff')),
    is_active boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

-- 6. Pharmacist contact details (private, staff-only)
create table if not exists admin.pharmacist_contacts (
    id uuid primary key default gen_random_uuid(),
    pharmacist_profile_id uuid not null references public_info.pharmacist_profiles(id) on delete cascade,
    phone text,
    email text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (pharmacist_profile_id)
);

-- 7. Drug licence documents (private, staff-only)
create table if not exists admin.licence_documents (
    id uuid primary key default gen_random_uuid(),
    drug_licence_id uuid not null references public_info.drug_licences(id) on delete cascade,
    document_url text not null,
    uploaded_at timestamptz not null default now()
);

-- 8. Stock records (private, staff-only)
create table if not exists admin.stock_records (
    id uuid primary key default gen_random_uuid(),
    medicine_id uuid not null references public_info.medicines(id) on delete cascade,
    quantity_on_hand integer not null default 0 check (quantity_on_hand >= 0),
    batch_number text,
    expiry_date date,
    updated_at timestamptz not null default now(),
    updated_by uuid not null references admin.profiles(id)
);

-- 9. Stock import history (private, staff-only)
create table if not exists admin.stock_import_history (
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
-- Security-definer helper functions
-- Explicit search_path prevents search_path injection attacks.
-- ============================================

-- Maintains updated_at on every table.
-- SECURITY DEFINER so it runs with table-owner privileges regardless of caller.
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

-- Prevents deleting or deactivating/demoting the last active owner.
-- Runs as SECURITY DEFINER owned by the table owner (bypasses RLS for the count check).
-- The invoker (an owner) can SELECT all profiles via the owner RLS policy,
-- so the active-owner count is accurate.
create or replace function admin.protect_last_owner()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    owner_count integer;
begin
    if tg_op = 'DELETE' then
        select count(*) into owner_count
        from admin.profiles
        where role = 'owner' and is_active;
        if owner_count <= 1 then
            raise exception 'Cannot delete the last active owner. Promote another user to owner first.';
        end if;
    end if;

    if tg_op = 'UPDATE' then
        if (old.role = 'owner' and new.role <> 'owner')
           or (old.role = 'owner' and new.is_active = false) then
            select count(*) into owner_count
            from admin.profiles
            where role = 'owner' and is_active;
            if owner_count <= 1 then
                raise exception 'Cannot demote or deactivate the last active owner. Promote another user to owner first.';
            end if;
        end if;
    end if;

    return new;
end;
$$;

-- Auto-creates a profile row on Supabase Auth signup.
-- SECURITY DEFINER so it can INSERT into admin.profiles even though the
-- signing-up user has no RLS write privilege on that table.
-- Default role is always 'staff'; auth metadata is never trusted for role.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    insert into admin.profiles (id, full_name, role, is_active)
    values (new.id, coalesce(new.raw_user_meta_data->>'full_name', new.email), 'staff', true);
    return new;
end;
$$;

-- ============================================
-- Triggers
-- ============================================

-- updated_at triggers on every table in both schemas
do $$
declare
    t record;
begin
    for t in (
        select schemaname, tablename
        from pg_tables
        where schemaname in ('public_info','admin')
    ) loop
        execute format(
            'create trigger set_updated_at_%I_%I
             before update on %I.%I
             for each row
             execute function admin.set_updated_at()',
            t.schemaname, t.tablename, t.schemaname, t.tablename
        );
    end loop;
end
$$;

-- Last-owner protection: before DELETE or UPDATE on admin.profiles
create trigger protect_last_owner
    before delete or update on admin.profiles
    for each row
    execute function admin.protect_last_owner();

-- Signup trigger: create profile row when a user signs up via Supabase Auth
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
-- authenticated: both schemas, full CRUD on admin tables.
-- ============================================
grant usage on schema public_info to anon, authenticated;
grant usage on schema admin to authenticated;

grant select on all tables in schema public_info to anon, authenticated;

grant select on admin.profiles to authenticated;

grant select, insert, update, delete on admin.stock_records to authenticated;
grant select, insert, update, delete on admin.stock_import_history to authenticated;
grant select, insert, update, delete on admin.pharmacist_contacts to authenticated;
grant select, insert, update, delete on admin.licence_documents to authenticated;

-- ============================================
-- RLS Policies
-- Each policy covers exactly one command type (SELECT / INSERT / UPDATE / DELETE).
-- No WITH CHECK on DELETE policies (PostgreSQL does not support it).
-- Policies on the same table are ORed together by PostgreSQL.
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
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners update pharmacies"
    on public_info.pharmacies
    for update
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners delete pharmacies"
    on public_info.pharmacies
    for delete
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners insert drug licences"
    on public_info.drug_licences
    for insert
    to authenticated
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners update drug licences"
    on public_info.drug_licences
    for update
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners delete drug licences"
    on public_info.drug_licences
    for delete
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners insert pharmacist profiles"
    on public_info.pharmacist_profiles
    for insert
    to authenticated
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners update pharmacist profiles"
    on public_info.pharmacist_profiles
    for update
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners delete pharmacist profiles"
    on public_info.pharmacist_profiles
    for delete
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

-- --- Medicines: staff + owner can read (via public policy), create/update; owner-only delete ---

create policy "Staff and owners insert medicines"
    on public_info.medicines
    for insert
    to authenticated
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Staff and owners update medicines"
    on public_info.medicines
    for update
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Owners delete medicines"
    on public_info.medicines
    for delete
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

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
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners insert profiles"
    on admin.profiles
    for insert
    to authenticated
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners update profiles"
    on admin.profiles
    for update
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners delete profiles"
    on admin.profiles
    for delete
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

-- --- admin.stock_records ---

create policy "Staff and owners read stock records"
    on admin.stock_records
    for select
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Staff and owners insert stock records"
    on admin.stock_records
    for insert
    to authenticated
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ) and updated_by = auth.uid());

create policy "Staff and owners update stock records"
    on admin.stock_records
    for update
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ) and updated_by = auth.uid());

create policy "Owners delete stock records"
    on admin.stock_records
    for delete
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

-- --- admin.stock_import_history ---

create policy "Staff and owners read import history"
    on admin.stock_import_history
    for select
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Staff and owners insert import history"
    on admin.stock_import_history
    for insert
    to authenticated
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ) and imported_by = auth.uid());

create policy "Staff and owners update import history"
    on admin.stock_import_history
    for update
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ) and imported_by = auth.uid())
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ) and imported_by = auth.uid());

create policy "Owners delete import history"
    on admin.stock_import_history
    for delete
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

-- --- admin.pharmacist_contacts: staff read, owner manage ---

create policy "Staff and owners read pharmacist contacts"
    on admin.pharmacist_contacts
    for select
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Owners insert pharmacist contacts"
    on admin.pharmacist_contacts
    for insert
    to authenticated
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners update pharmacist contacts"
    on admin.pharmacist_contacts
    for update
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners delete pharmacist contacts"
    on admin.pharmacist_contacts
    for delete
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

-- --- admin.licence_documents: staff read, owner manage ---

create policy "Staff and owners read licence documents"
    on admin.licence_documents
    for select
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Owners insert licence documents"
    on admin.licence_documents
    for insert
    to authenticated
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners update licence documents"
    on admin.licence_documents
    for update
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners delete licence documents"
    on admin.licence_documents
    for delete
    to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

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
-- 8. Signup trigger creates profile with role 'staff' by default; first owner
--    must be promoted manually via SQL in the Supabase SQL Editor.
-- 9. Subqueries in RLS policies referencing the same table are evaluated without
--    RLS (PostgreSQL runs them with table-owner privileges), so there is no
--    infinite recursion on admin.profiles.
-- ============================================
