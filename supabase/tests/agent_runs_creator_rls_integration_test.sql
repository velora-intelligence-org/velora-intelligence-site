\set ON_ERROR_STOP on

-- Disposable PostgreSQL 17 integration test for the agent_runs creator boundary.
-- This executes the actual migration with two members and one non-member.
do $roles$
begin
  if not exists (select 1 from pg_roles where rolname='authenticated') then
    create role authenticated nologin;
  end if;
end
$roles$;

create schema auth;
create schema private;
create or replace function auth.uid()
returns uuid language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create table public.organizations(id uuid primary key, owner_id uuid not null);
create table public.organization_members(organization_id uuid not null, user_id uuid not null);
create or replace function private.is_org_member(p_organization_id uuid)
returns boolean language sql stable security definer
set search_path = public, auth, pg_temp
as $$
  select exists (
    select 1 from public.organization_members m
    where m.organization_id = p_organization_id
      and m.user_id = auth.uid()
  );
$$;
grant usage on schema auth, private to authenticated;
grant execute on function auth.uid() to authenticated;
grant execute on function private.is_org_member(uuid) to authenticated;

create table public.agent_runs (
  id uuid primary key,
  organization_id uuid not null,
  user_id uuid not null,
  task text,
  status text not null default 'queued',
  created_at timestamptz not null default now()
);
insert into public.organizations(id,owner_id) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111');
insert into public.organization_members(organization_id,user_id) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111'),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','22222222-2222-4222-8222-222222222222');
insert into public.agent_runs(id,organization_id,user_id,task) values
 ('10000000-0000-4000-8000-000000000001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','creator A private task'),
 ('20000000-0000-4000-8000-000000000002','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','22222222-2222-4222-8222-222222222222','creator B private task');

grant select, insert on public.agent_runs to authenticated;
\ir ../migrations/20270102090000_agent_runs_creator_rls.sql

-- Member B must not see A's history, but may see and create B's own history.
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
set role authenticated;
do $member_b$
declare n integer;
begin
  select count(*) into n from public.agent_runs;
  if n <> 1 then raise exception 'Member B expected exactly one own row, got %', n; end if;
  if exists(select 1 from public.agent_runs where user_id='11111111-1111-4111-8111-111111111111') then
    raise exception 'Member B can read creator A history';
  end if;
  insert into public.agent_runs(id,organization_id,user_id,task)
  values ('30000000-0000-4000-8000-000000000003','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          '22222222-2222-4222-8222-222222222222','new B task');
  begin
    insert into public.agent_runs(id,organization_id,user_id,task)
    values ('40000000-0000-4000-8000-000000000004','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
            '11111111-1111-4111-8111-111111111111','spoofed A task');
    raise exception 'Member B inserted a row owned by creator A';
  exception when insufficient_privilege then null;
  end;
end
$member_b$;
reset role;

-- Creator A sees only A's row; B's additional row remains private.
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
set role authenticated;
do $member_a$
declare n integer;
begin
  select count(*) into n from public.agent_runs;
  if n <> 1 then raise exception 'Creator A expected exactly one own row, got %', n; end if;
  if exists(select 1 from public.agent_runs where user_id='22222222-2222-4222-8222-222222222222') then
    raise exception 'Creator A can read creator B history';
  end if;
end
$member_a$;
reset role;

-- A non-member must neither read nor create rows in the organization.
select set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',false);
set role authenticated;
do $non_member$
declare n integer;
begin
  select count(*) into n from public.agent_runs;
  if n <> 0 then raise exception 'Non-member unexpectedly read % agent run rows', n; end if;
  begin
    insert into public.agent_runs(id,organization_id,user_id,task)
    values ('50000000-0000-4000-8000-000000000005','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
            '33333333-3333-4333-8333-333333333333','outsider task');
    raise exception 'Non-member inserted an agent run';
  exception when insufficient_privilege then null;
  end;
end
$non_member$;
reset role;

select 'PASS: agent_runs creator isolation, member access, non-member denial, and insert ownership' as result;
