\set ON_ERROR_STOP on
-- Disposable Supabase-Postgres fixture with the production migration role:
-- supabase_admin is the fixture superuser; postgres is a non-superuser owner.
do $roles$
begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin; end if;
  if not exists (select 1 from pg_roles where rolname='postgres') then create role postgres login; end if;
end
$roles$;

alter role postgres with login nosuperuser nocreatedb nocreaterole password 'postgres';
grant all privileges on database postgres to postgres;

create schema if not exists auth;
create schema if not exists private;
grant usage on schema auth, private to authenticated;
grant usage, create on schema private to postgres;
grant usage, create on schema public to postgres;

create or replace function auth.uid()
returns uuid language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;

-- Seed both observed default ACLs. Only postgres's ACL is alterable by the
-- production migration executor; supabase_admin's is intentionally retained.
alter default privileges for role postgres in schema public
  grant references, trigger, truncate, maintain on tables to anon, authenticated, service_role;
alter default privileges for role supabase_admin in schema public
  grant references, trigger, truncate, maintain on tables to anon, authenticated, service_role;

set role postgres;
create table public.organization_members (
  organization_id uuid not null,
  user_id uuid not null,
  role text not null,
  primary key (organization_id,user_id)
);
create table public.global_funding_applications (
  id uuid primary key,
  user_id uuid not null,
  organization_id uuid not null
);
create table public.global_funding_submission_authorizations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  organization_id uuid not null,
  application_id uuid not null
);
create table public.permission_boundary_probe (id bigint primary key);

create or replace function private.is_org_member(
  p_org_id uuid,
  p_roles text[] default null::text[]
)
returns boolean
language sql stable security definer
set search_path to ''
as $function$
  select exists (
    select 1 from public.organization_members m
    where m.organization_id = p_org_id
      and m.user_id = (select auth.uid())
      and (p_roles is null or m.role = any(p_roles))
  );
$function$;
grant execute on function private.is_org_member(uuid,text[]) to authenticated;

alter table public.global_funding_applications enable row level security;
create policy funding_applications_select_own on public.global_funding_applications
  for select to authenticated using (user_id = (select auth.uid()));
alter table public.global_funding_submission_authorizations enable row level security;
reset role;

-- Reproduce the unsafe existing grants while retaining ordinary RLS CRUD.
grant select, references, trigger, truncate, maintain on all tables in schema public to anon;
grant select, insert, update, delete, references, trigger, truncate, maintain
  on all tables in schema public to authenticated, service_role;
grant references (id) on table public.global_funding_applications to authenticated;
grant usage on schema public to anon, authenticated, service_role;

insert into public.organization_members (organization_id,user_id,role) values
('30000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','member'),
('30000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001','member');

insert into public.global_funding_applications (id,user_id,organization_id) values
('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000001'),
('10000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000002');
