\set ON_ERROR_STOP on

do $roles$
begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
end
$roles$;

create schema if not exists auth;
create or replace function auth.uid()
returns uuid language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;

create table auth.users(id uuid primary key);
create table public.organizations(id uuid primary key, owner_id uuid not null);
create table public.organization_members(organization_id uuid not null, user_id uuid not null);

insert into auth.users(id) values
 ('11111111-1111-4111-8111-111111111111'),
 ('22222222-2222-4222-8222-222222222222');
insert into public.organizations(id, owner_id)
values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111');
insert into public.organization_members(organization_id,user_id)
values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','22222222-2222-4222-8222-222222222222');

grant select on public.organizations, public.organization_members to authenticated;

\ir ../migrations/20261222120000_velora_provider_access_requests.sql

select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
set role authenticated;

insert into public.velora_provider_access_requests(
 organization_id,created_by,provider_key,official_request_url,request_body
) values (
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 '11111111-1111-4111-8111-111111111111',
 'test-provider','https://provider.example/request','Draft request'
);

do $invalid_vault_ref$
begin
  begin
    insert into public.velora_provider_access_requests(
      organization_id,created_by,provider_key,official_request_url,request_body,credential_secret_ref
    ) values (
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      '11111111-1111-4111-8111-111111111111',
      'test-provider','https://provider.example/request','Invalid vault ref','vault:bad value'
    );
    raise exception 'FAIL: malformed Vault reference was accepted';
  exception when check_violation then null;
  end;
end
$invalid_vault_ref$;

do $approval_gate$
begin
  begin
    insert into public.velora_provider_access_requests(
      organization_id,created_by,provider_key,status,official_request_url,request_body
    ) values (
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      '11111111-1111-4111-8111-111111111111',
      'test-provider','approved_to_submit','https://provider.example/request','Must not pass'
    );
    raise exception 'FAIL: approval state without owner approval was accepted';
  exception when check_violation then null;
  end;
end
$approval_gate$;

do $submission_gate$
begin
  begin
    insert into public.velora_provider_access_requests(
      organization_id,created_by,provider_key,status,official_request_url,request_body,
      owner_approved_by,owner_approved_at
    ) values (
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      '11111111-1111-4111-8111-111111111111',
      'test-provider','submitted_by_owner','https://provider.example/request','Must not pass',
      '11111111-1111-4111-8111-111111111111',now()
    );
    raise exception 'FAIL: submitted state without submitted_at was accepted';
  exception when check_violation then null;
  end;
end
$submission_gate$;

select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $member_cannot_insert$
begin
  begin
    insert into public.velora_provider_access_requests(
      organization_id,created_by,provider_key,official_request_url,request_body
    ) values (
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      '22222222-2222-4222-8222-222222222222',
      'test-provider','https://provider.example/request','Non-owner must not create request'
    );
    raise exception 'FAIL: workspace member created a provider access request';
  exception when insufficient_privilege then null;
  end;
end
$member_cannot_insert$;

reset role;
select 'provider access request migration syntax, constraints, RLS and grants passed' as result;
