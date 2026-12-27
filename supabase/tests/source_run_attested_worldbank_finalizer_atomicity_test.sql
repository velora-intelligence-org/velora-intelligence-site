\\set ON_ERROR_STOP on
begin;
create extension if not exists pgtap with schema extensions;

-- Independent World Bank fixtures use the same isolated HMAC key/helper as the TED test.
insert into velora_private.source_attestation_keys
  (key_id,key_material,enabled,not_before,not_after)
values
  ('test-key-2026-02',pg_catalog.decode(repeat('22',32),'hex'),true,
   '2026-01-01T00:00:00Z','2028-01-01T00:00:00Z');

create or replace function public.test_worldbank_attestation_signature(p_fields text[])
returns text
language sql
security definer
set search_path = ''
as $function$
  select pg_catalog.encode(
    extensions.hmac(
      velora_private.canonical_source_run_manifest(p_fields),
      pg_catalog.decode(repeat('22',32),'hex'),
      'sha256'
    ),
    'hex'
  );
$function$;
revoke all on function public.test_worldbank_attestation_signature(text[]) from public, anon, authenticated;
grant execute on function public.test_worldbank_attestation_signature(text[]) to service_role;

select plan(4);

create function public.fail_attested_worldbank_atomicity_fixture()
returns trigger language plpgsql as $trigger$
begin
  if new.id = '61000000-0000-4000-8000-000000000002'::uuid
     and new.status = 'succeeded' then
    raise exception 'forced attested World Bank wrapper finalization failure';
  end if;
  return new;
end
$trigger$;
create trigger fail_attested_worldbank_atomicity_fixture
before update on public.sector_source_runs
for each row execute function public.fail_attested_worldbank_atomicity_fixture();

do $fixture_setup$
begin
  insert into public.sector_source_runs(
    id,organization_id,source_registry_id,source_name,importer_key,status,started_at
  ) values
  ('61000000-0000-4000-8000-000000000001',
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
   '323e4567-e89b-42d3-a456-426614174000',
   'World Bank Group Procurement Notice dataset','worldbank','running',
   pg_catalog.clock_timestamp() - interval '1 minute'),
  ('61000000-0000-4000-8000-000000000002',
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
   '323e4567-e89b-42d3-a456-426614174000',
   'World Bank Group Procurement Notice dataset','worldbank','running',
   pg_catalog.clock_timestamp() - interval '1 minute');
end
$fixture_setup$;

set role service_role;
set request.jwt.claim.role = 'service_role';

do $successful_atomic_finalization$
declare
  v_run_id uuid := '61000000-0000-4000-8000-000000000001';
  v_now_ms bigint := floor(extract(epoch from pg_catalog.clock_timestamp()) * 1000)::bigint;
  v_fields text[] := array[
    '1','test-key-2026-02','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '323e4567-e89b-42d3-a456-426614174000',
    '61000000-0000-4000-8000-000000000001',
    'worldbank','World Bank Group Procurement Notice dataset',
    'https://search.worldbank.org/api/v2/procnotices','worldbank-procnotices-v1',repeat('d',64),
    '0','0','200','0','0','0','0','0','0','0','WorldBankSuccessNonce_1234567890'
  ];
begin
  v_fields[11] := (v_now_ms - 3000)::text;
  v_fields[12] := (v_now_ms - 1000)::text;
  perform public.finalize_worldbank_import_run_attested(
    v_fields, public.test_worldbank_attestation_signature(v_fields),
    v_run_id,'[]'::jsonb,0,0,0,0,0,'{"atomicity_test":"success"}'::jsonb
  );
end
$successful_atomic_finalization$;

reset role;
select is(
  (select status from public.sector_source_runs
   where id='61000000-0000-4000-8000-000000000001'),
  'succeeded',
  'attested World Bank wrapper commits the source-run finalization'
);
select is(
  (select count(*) from public.sector_source_verification_evidence
   where source_run_id='61000000-0000-4000-8000-000000000001'),
  1::bigint,
  'attested World Bank wrapper commits its evidence with the successful run'
);

set role service_role;
do $failed_atomic_finalization$
declare
  v_run_id uuid := '61000000-0000-4000-8000-000000000002';
  v_now_ms bigint := floor(extract(epoch from pg_catalog.clock_timestamp()) * 1000)::bigint;
  v_fields text[] := array[
    '1','test-key-2026-02','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '323e4567-e89b-42d3-a456-426614174000',
    '61000000-0000-4000-8000-000000000002',
    'worldbank','World Bank Group Procurement Notice dataset',
    'https://search.worldbank.org/api/v2/procnotices','worldbank-procnotices-v1',repeat('e',64),
    '0','0','200','0','0','0','0','0','0','0','WorldBankFailureNonce_1234567890'
  ];
  v_failed boolean := false;
begin
  v_fields[11] := (v_now_ms - 3000)::text;
  v_fields[12] := (v_now_ms - 1000)::text;
  begin
    perform public.finalize_worldbank_import_run_attested(
      v_fields, public.test_worldbank_attestation_signature(v_fields),
      v_run_id,'[]'::jsonb,0,0,0,0,0,'{"atomicity_test":"forced_rollback"}'::jsonb
    );
  exception when raise_exception then
    if sqlerrm = 'forced attested World Bank wrapper finalization failure' then
      v_failed := true;
    else
      raise;
    end if;
  end;
  if not v_failed then
    raise exception 'expected downstream World Bank finalizer failure was not raised';
  end if;
end
$failed_atomic_finalization$;

reset role;
select is(
  (select status from public.sector_source_runs
   where id='61000000-0000-4000-8000-000000000002'),
  'running',
  'failed attested World Bank finalization leaves the source run running'
);
select is(
  (select count(*) from public.sector_source_verification_evidence
   where source_run_id='61000000-0000-4000-8000-000000000002'),
  0::bigint,
  'failed attested World Bank finalization rolls back its evidence append'
);

select * from finish();
rollback;
