\set ON_ERROR_STOP on
do $roles$
begin
  if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
end $roles$;

create schema if not exists auth;
create schema if not exists private;
create table if not exists auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $uid$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$uid$;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;

create table public.organizations(id uuid primary key);
create table public.organization_members(
  organization_id uuid not null references public.organizations(id),
  user_id uuid not null references auth.users(id),
  role text not null,
  primary key(organization_id,user_id)
);
create function private.is_org_member(p_org_id uuid,p_roles text[] default null)
returns boolean language sql stable security definer set search_path=''
as $member_check$
  select exists(select 1 from public.organization_members m
    where m.organization_id=p_org_id and m.user_id=(select auth.uid())
    and (p_roles is null or m.role=any(p_roles)))
$member_check$;
grant usage on schema private to authenticated;
grant execute on function private.is_org_member(uuid,text[]) to authenticated;

create table public.global_discovery_run_history(
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  source_id uuid,
  created_by uuid references auth.users(id),
  source_code text not null,
  query_text text,
  country_filter text,
  run_status text not null check(run_status in ('success','partial','failed')),
  result_count integer not null default 0 check(result_count>=0),
  duplicate_count integer not null default 0 check(duplicate_count>=0),
  duration_ms integer check(duration_ms is null or duration_ms>=0),
  error_message text,
  retrieved_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
alter table public.global_discovery_run_history enable row level security;
create policy discovery_runs_insert_member on public.global_discovery_run_history
  for insert to authenticated
  with check(private.is_org_member(organization_id) and created_by=(select auth.uid()));
create policy discovery_runs_select_member on public.global_discovery_run_history
  for select to authenticated using(private.is_org_member(organization_id));
create policy discovery_runs_update_member on public.global_discovery_run_history
  for update to authenticated using(private.is_org_member(organization_id))
  with check(private.is_org_member(organization_id));
create policy discovery_runs_delete_admin on public.global_discovery_run_history
  for delete to authenticated using(private.is_org_member(organization_id,array['owner','admin']));

-- Production-shaped source-run table used by the existing history trigger.
create table public.sector_source_runs(
  id uuid primary key,
  organization_id uuid not null,
  created_by uuid,
  status text not null,
  importer_key text,
  source_name text,
  candidate_count integer,
  fetched_count integer,
  duplicate_count integer,
  error_summary text,
  started_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now()
);
grant select,insert,update on public.sector_source_runs to service_role;

grant usage on schema public to authenticated,service_role;
grant select,insert,update,delete on public.global_discovery_run_history to authenticated,service_role;
grant truncate,references,trigger,maintain on public.global_discovery_run_history to authenticated,service_role;
insert into auth.users(id) values('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
insert into public.organizations(id) values('11111111-1111-4111-8111-111111111111');
insert into public.organization_members(organization_id,user_id,role)
values('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','owner');
