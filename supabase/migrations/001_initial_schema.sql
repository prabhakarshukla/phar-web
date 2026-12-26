-- Phase 1 database schema — Pharmacy website (Lucknow, Uttar Pradesh)
--
-- This file is a design artifact only. Do not connect to Supabase from this repository.
-- Apply manually in the Supabase SQL Editor, one statement block at a time, when the
-- client is ready. Review docs/architecture.md and docs/decisions.md before applying.
--
-- IMPORTANT (Supabase-specific):
-- 1. Tables are created in custom schemas `public_info` and `admin`, NOT `public`.
--    Supabase's auto-generated REST/GraphQL API exposes ONLY the `public` schema by
--    default. Before the frontend can read/write these tables, add both schemas to the
--    project's exposed API schemas (Dashboard -> Project Settings -> API -> Exposed
--    schemas, or via the Supabase CLI config). Documented in docs/architecture.md.
-- 2. RLS policies restrict ROWS but do not GRANT base table privileges. Explicit GRANT
--    statements for `anon` and `authenticated` are included below.
-- 3. gen_random_uuid() is native in PostgreSQL 13+ (Supabase runs PG14+); no pgcrypto
--    extension is required.

-- ============================================
-- Schema separation
-- public_info : data readable by the public website
-- admin       : staff-only data (profiles, import history, private documents)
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
-- updated_at triggers on every table
-- ============================================
create or replace function admin.set_updated_at()
returns trigger as $$
begin
    new.updated_at = now();
    return new;
end;
$$ language plpgsql;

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

-- ============================================
-- Auto-create profile row on Supabase Auth signup
-- Default role is 'staff'; the first owner must be promoted manually
-- (documented in docs/architecture.md, section "First-owner bootstrap").
-- ============================================
create or replace function public.handle_new_user()
returns trigger as $$
begin
    insert into admin.profiles (id, full_name, role, is_active)
    values (new.id, coalesce(new.raw_user_meta_data->>'full_name', new.email), 'staff', true);
    return new;
end;
$$ language plpgsql;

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

-- --- Base table privileges (RLS restricts rows; these GRANTs enable access) ---
-- anon: no privileges on admin schema/tables (defense in depth).
-- authenticated: privileges on both schemas; RLS enforces row-level rules.
grant usage on schema public_info to anon, authenticated;
grant usage on schema admin to authenticated;

grant select on all tables in schema public_info to anon, authenticated;

grant select on admin.profiles to authenticated;
grant insert, update, delete on admin.profiles to authenticated;

grant select, insert, update, delete on admin.stock_records to authenticated;
grant select, insert, update, delete on admin.stock_import_history to authenticated;
grant select, insert, update, delete on admin.pharmacist_contacts to authenticated;
grant select, insert, update, delete on admin.licence_documents to authenticated;

-- --- Public read (anonymous + authenticated) ---
create policy "Public can read pharmacy info"
    on public_info.pharmacies for select to anon, authenticated using (true);
create policy "Public can read drug licences"
    on public_info.drug_licences for select to anon, authenticated using (true);
create policy "Public can read pharmacist profiles"
    on public_info.pharmacist_profiles for select to anon, authenticated using (true);
create policy "Public can read medicines"
    on public_info.medicines for select to anon, authenticated using (true);

-- --- Pharmacy info writes: active owners only ---
create policy "Owners manage pharmacy info"
    on public_info.pharmacies for all to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners manage drug licences"
    on public_info.drug_licences for all to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Owners manage pharmacist profiles"
    on public_info.pharmacist_profiles for all to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

-- --- Medicines: staff create/read/update; owners delete ---
create policy "Staff manage medicines"
    on public_info.medicines for select, insert, update to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Owners delete medicines"
    on public_info.medicines for delete to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

-- --- admin.profiles ---
create policy "Users read own profile"
    on admin.profiles for select to authenticated
    using (auth.uid() = id);

create policy "Owners read all profiles"
    on admin.profiles for select to authenticated
    using (exists (
        select 1 from admin.profiles p2
        where p2.id = auth.uid() and p2.role = 'owner' and p2.is_active
    ));

create policy "Owners manage staff accounts"
    on admin.profiles for all to authenticated
    using (exists (
        select 1 from admin.profiles p2
        where p2.id = auth.uid() and p2.role = 'owner' and p2.is_active
    ))
    with check (exists (
        select 1 from admin.profiles p2
        where p2.id = auth.uid() and p2.role = 'owner' and p2.is_active
    ));

-- --- admin.stock_records ---
create policy "Staff read stock records"
    on admin.stock_records for select to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Staff create stock records"
    on admin.stock_records for insert to authenticated
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ) and updated_by = auth.uid());

create policy "Staff update stock records"
    on admin.stock_records for update to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ) and updated_by = auth.uid());

create policy "Owners manage stock records"
    on admin.stock_records for all to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

-- --- admin.stock_import_history ---
create policy "Staff read import history"
    on admin.stock_import_history for select to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Staff create import history"
    on admin.stock_import_history for insert to authenticated
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ) and imported_by = auth.uid());

create policy "Staff update own import history"
    on admin.stock_import_history for update to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ) and imported_by = auth.uid())
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ) and imported_by = auth.uid());

create policy "Owners manage import history"
    on admin.stock_import_history for all to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

-- --- admin.pharmacist_contacts and admin.licence_documents: owners manage, staff read ---
create policy "Staff read pharmacist contacts"
    on admin.pharmacist_contacts for select to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Owners manage pharmacist contacts"
    on admin.pharmacist_contacts for all to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

create policy "Staff read licence documents"
    on admin.licence_documents for select to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role in ('owner','staff') and is_active
    ));

create policy "Owners manage licence documents"
    on admin.licence_documents for all to authenticated
    using (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ))
    with check (exists (
        select 1 from admin.profiles
        where id = auth.uid() and role = 'owner' and is_active
    ));

-- ============================================
-- FIRST OWNER BOOTSTRAP (run once, manually, in the Supabase SQL Editor)
-- ============================================
-- There is no owner after the migration runs. The signup trigger gives every new
-- user role 'staff'. To create the first owner:
--
--   1. Have the intended owner sign up through the website/Supabase Auth.
--      This creates an auth.users row and (via the trigger) a staff profile.
--   2. Find the new user's auth ID:
--        select id, email, raw_user_meta_data from auth.users
--        where email = 'owner@example.com';
--   3. Promote that user to owner:
--        update admin.profiles
--        set role = 'owner'
--        where id = '<auth-user-id-from-step-2>';
--   4. Verify:
--        select id, full_name, role, is_active from admin.profiles;
--
-- Until step 3 is completed, no owner exists, so no one can manage pharmacy info,
-- licences, staff accounts, or delete stock records. Do not delete the last owner
-- profile; the system would be locked and recoverable only via direct SQL Editor
-- access as the postgres/superuser role.
-- ============================================

-- ============================================
-- Notes
-- ============================================
-- 1. Frontend uses SUPABASE_ANON_KEY only; RLS mediates all access.
-- 2. SUPABASE_SERVICE_ROLE_KEY must never appear in frontend code.
-- 3. Anonymous users have no write policy on any table -> writes are denied.
-- 4. Anonymous users have NO privileges on the admin schema -> cannot access private tables.
-- 5. Client-side role checks are supplementary only; RLS is the enforcement boundary.
-- 6. Cross-schema foreign keys (admin -> public_info) work normally in PostgreSQL.
-- ============================================
