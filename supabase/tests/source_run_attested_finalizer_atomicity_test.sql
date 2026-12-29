\set ON_ERROR_STOP on
begin;
create extension if not exists pgtap with schema extensions;

-- The writer test rolls back its fixtures; this test owns an isolated test key/helper.
insert into velora_private.source_attestation_keys
  (key_id,key_material,enabled,not_before,not_after)
values
  ('test-key-2026-01',pg_catalog.decode(repeat('11',32),'hex'),true,
   '2026-01-01T00:00:00Z','2028-01-01T00:00:00Z');

create or replace function public.test_source_run_attestation_signature(p_fields text[])
returns text
language sql
security definer
set search_path = ''
as $function$
  select pg_catalog.encode(
    extensions.hmac(
      velora_private.canonical_source_run_manifest(p_fields),
      pg_catalog.decode(repeat('11',32),'hex'),
      'sha256'
    ),
    'hex'
  );
$function$;
revoke all on function public.test_source_run_attestation_signature(text[]) from public, anon, authenticated;
grant execute on function public.test_source_run_attestation_signature(text[]) to service_role;

select plan(4);

-- Force a downstream run-ledger failure after the attestation writer has inserted evidence.
create function public.fail_attested_ted_atomicity_fixture()
returns trigger language plpgsql as $trigger$
begin
  if new.id = '60000000-0000-4000-8000-000000000002'::uuid
     and new.status = 'succeeded' then
    raise exception 'forced attested wrapper finalization failure';
  end if;
  return new;
end
$trigger$;
create trigger fail_attested_ted_atomicity_fixture
before update on public.sector_source_runs
for each row execute function public.fail_attested_ted_atomicity_fixture();

-- Seed fixtures as the migration-test owner; service_role is used only for the wrapper calls.
do $fixture_setup$
declare
  v_lease timestamptz := pg_catalog.clock_timestamp() - interval '10 seconds';
begin
  insert into public.sector_source_runs(
    id,organization_id,source_registry_id,source_name,importer_key,status,started_at
  ) values
  ('60000000-0000-4000-8000-000000000001',
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
   '123e4567-e89b-42d3-a456-426614174000',
   'TED Europe public procurement Search API','ted','running',
   pg_catalog.clock_timestamp() - interval '1 minute'),
  ('60000000-0000-4000-8000-000000000002',
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
   '123e4567-e89b-42d3-a456-426614174000',
   'TED Europe public procurement Search API','ted','running',
   pg_catalog.clock_timestamp() - interval '1 minute');

  insert into public.ted_iteration_state(
    id,organization_id,source_name,status,updated_at
  ) values
  ('70000000-0000-0000-0000-000000000001',
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
   'TED Europe public procurement Search API','running',v_lease),
  ('70000000-0000-0000-0000-000000000002',
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
   'TED Europe public procurement Search API','running',v_lease);
end
$fixture_setup$;

set role service_role;
set request.jwt.claim.role = 'service_role';

do $successful_atomic_finalization$
declare
  v_run_id uuid := '60000000-0000-4000-8000-000000000001';
  v_state_id uuid := '70000000-0000-0000-0000-000000000001';
  v_lease timestamptz;
  v_now_ms bigint := floor(extract(epoch from pg_catalog.clock_timestamp()) * 1000)::bigint;
  v_fields text[] := array[
    '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000',
    '60000000-0000-4000-8000-000000000001',
    'ted','TED Europe public procurement Search API',
    'https://api.ted.europa.eu/v3/notices/search','ted-notices-v1',repeat('b',64),
    '0','0','200','1','1','1','1','0','0','0','AtomicSuccessNonce_1234567890'
  ];
begin
  select updated_at into v_lease from public.ted_iteration_state where id = v_state_id;
  v_fields[11] := (v_now_ms - 3000)::text;
  v_fields[12] := (v_now_ms - 1000)::text;
  perform public.finalize_ted_import_run_attested(
    v_fields, public.test_source_run_attestation_signature(v_fields),
    v_run_id,v_state_id,v_lease,null,1,1,1,'completed',
    pg_catalog.clock_timestamp(),1,1,1,0,0,'{"atomicity_test":"success"}'::jsonb
  );
end
$successful_atomic_finalization$;

reset role;
select is(
  (select status from public.sector_source_runs
   where id='60000000-0000-4000-8000-000000000001'),
  'succeeded',
  'attested TED wrapper commits the source-run finalization'
);
select is(
  (select count(*) from public.sector_source_verification_evidence
   where source_run_id='60000000-0000-4000-8000-000000000001'),
  1::bigint,
  'attested TED wrapper commits its evidence with the successful run'
);

set role service_role;
do $failed_atomic_finalization$
declare
  v_run_id uuid := '60000000-0000-4000-8000-000000000002';
  v_state_id uuid := '70000000-0000-0000-0000-000000000002';
  v_lease timestamptz;
  v_now_ms bigint := floor(extract(epoch from pg_catalog.clock_timestamp()) * 1000)::bigint;
  v_fields text[] := array[
    '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000',
    '60000000-0000-4000-8000-000000000002',
    'ted','TED Europe public procurement Search API',
    'https://api.ted.europa.eu/v3/notices/search','ted-notices-v1',repeat('c',64),
    '0','0','200','1','1','1','1','0','0','0','AtomicFailureNonce_1234567890'
  ];
  v_failed boolean := false;
begin
  select updated_at into v_lease from public.ted_iteration_state where id = v_state_id;
  v_fields[11] := (v_now_ms - 3000)::text;
  v_fields[12] := (v_now_ms - 1000)::text;

  begin
    perform public.finalize_ted_import_run_attested(
      v_fields, public.test_source_run_attestation_signature(v_fields),
      v_run_id,v_state_id,v_lease,null,1,1,1,'completed',
      pg_catalog.clock_timestamp(),1,1,1,0,0,'{"atomicity_test":"forced_rollback"}'::jsonb
    );
  exception when raise_exception then
    if sqlerrm = 'forced attested wrapper finalization failure' then
      v_failed := true;
    else
      raise;
    end if;
  end;
  if not v_failed then
    raise exception 'expected downstream finalizer failure was not raised';
  end if;
end
$failed_atomic_finalization$;

reset role;
select is(
  (select status from public.sector_source_runs
   where id='60000000-0000-4000-8000-000000000002'),
  'running',
  'failed attested TED finalization leaves the source run running'
);
select is(
  (select count(*) from public.sector_source_verification_evidence
   where source_run_id='60000000-0000-4000-8000-000000000002'),
  0::bigint,
  'failed attested TED finalization rolls back its evidence append'
);

select * from finish();
rollback;
