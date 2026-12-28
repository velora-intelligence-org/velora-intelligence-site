-- Disposable PostgreSQL 17 proof of the provider-attestor role boundary.
-- Run only in an isolated test database as a role allowed to CREATE ROLE/SCHEMA.
-- This is a contract test, NOT a production migration or credential provisioner.
\set ON_ERROR_STOP on
begin;

create role velora_attestor_test_service_role nologin bypassrls;
create role velora_attestor_test_issuer nologin nosuperuser nobypassrls;

do $role_attributes$
begin
  if (select rolsuper or rolbypassrls or rolcanlogin from pg_roles where rolname='velora_attestor_test_issuer') then
    raise exception 'Provider attestor must be non-superuser, NOLOGIN and NOBYPASSRLS';
  end if;
  if pg_has_role('velora_attestor_test_service_role','velora_attestor_test_issuer','MEMBER') then
    raise exception 'service_role must not be a member of the provider-attestor role';
  end if;
end;
$role_attributes$;

create schema provider_attestor_test;
revoke all on schema provider_attestor_test from public;
grant usage on schema provider_attestor_test to velora_attestor_test_issuer, velora_attestor_test_service_role;

create table provider_attestor_test.attestations (
  id uuid primary key,
  subject_id uuid not null,
  provider_key text not null,
  verified_at timestamptz not null,
  evidence_digest text not null
);
alter table private.provider_attestor_role_boundary_fixture enable row level security;
revoke all on table private.provider_attestor_role_boundary_fixture from public, velora_attestor_test_service_role;
grant insert on table private.provider_attestor_role_boundary_fixture to velora_attestor_test_issuer;
create policy provider_attestor_fixture_insert
  on private.provider_attestor_role_boundary_fixture
  for insert to velora_provider_attestor with check (true);

create function private.guard_provider_attestor_fixture()
returns trigger
language plpgsql
set search_path=''
as $guard$
begin
  if tg_op <> 'INSERT' then
    raise insufficient_privilege using message='Provider attestations are immutable; append a revocation event instead';
  end if;
  if current_user <> 'velora_attestor_test_issuer' then
    raise insufficient_privilege using message='Only the dedicated provider-attestor role may issue attestations';
  end if;
  return new;
end;
$guard$;
revoke all on function private.guard_provider_attestor_fixture() from public, anon, authenticated, service_role;
create trigger provider_attestor_fixture_guard
before insert or update or delete on private.provider_attestor_role_boundary_fixture
for each row execute function private.guard_provider_attestor_fixture();

-- Even if a future grant accidentally gives service_role INSERT, the trigger rejects it.
grant insert, update, delete on private.provider_attestor_role_boundary_fixture to service_role;
set role velora_attestor_test_service_role;
do $service_role_cannot_assume$
begin
  if pg_has_role(current_user,'velora_attestor_test_issuer','MEMBER') then
    raise exception 'FAIL: service_role can assume provider-attestor identity';
  end if;
end;
$service_role_cannot_assume$;
do $service_role_cannot_issue$
begin
  begin
    insert into private.provider_attestor_role_boundary_fixture
      (id,subject_id,provider_key,verified_at,evidence_digest)
    values ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','test-provider',now(),'sha256:test');
    raise exception 'FAIL: service_role issued provider attestation';
  exception when insufficient_privilege then
    null;
  end;
end;
$service_role_cannot_issue$;
reset role;

-- The dedicated role can issue a record, but cannot rewrite or delete it.
set role velora_attestor_test_issuer;
insert into private.provider_attestor_role_boundary_fixture
  (id,subject_id,provider_key,verified_at,evidence_digest)
values ('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','test-provider',now(),'sha256:attestor-fixture');
do $attestor_cannot_mutate$
begin
  begin
    update private.provider_attestor_role_boundary_fixture set provider_key='forged-provider'
    where id='10000000-0000-4000-8000-000000000002';
    raise exception 'FAIL: provider attestation was mutable';
  exception when insufficient_privilege then
    null;
  end;
  begin
    delete from private.provider_attestor_role_boundary_fixture
    where id='10000000-0000-4000-8000-000000000002';
    raise exception 'FAIL: provider attestation was deletable';
  exception when insufficient_privilege then
    null;
  end;
end;
$attestor_cannot_mutate$;
reset role;

do $final_assertions$
begin
  if (select count(*) from private.provider_attestor_role_boundary_fixture) <> 1 then
    raise exception 'Expected exactly one attestor-issued immutable fixture';
  end if;
  if exists (select 1 from private.provider_attestor_role_boundary_fixture where provider_key <> 'test-provider') then
    raise exception 'Unexpected mutation of attestation fixture';
  end if;
end;
$final_assertions$;

rollback;
