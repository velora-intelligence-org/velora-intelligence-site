\set ON_ERROR_STOP on
begin;

-- Test-only key; this value is never provisioned in a live environment.
insert into velora_private.source_attestation_keys
  (key_id,key_material,enabled,not_before,not_after)
values
  ('test-key-2026-01',pg_catalog.decode(repeat('11',32),'hex'),true,
   '2026-01-01T00:00:00Z','2028-01-01T00:00:00Z');

-- Test-only SECURITY DEFINER helper keeps dynamic timestamps and their HMACs in sync.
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

do $privileges$
begin
  if has_table_privilege('service_role','velora_private.source_attestation_keys','SELECT')
     or has_table_privilege('service_role','velora_private.source_attestation_keys','INSERT')
     or has_table_privilege('anon','velora_private.source_attestation_keys','SELECT')
     or has_table_privilege('authenticated','velora_private.source_attestation_keys','SELECT') then
    raise exception 'API roles must not access private attestation keys';
  end if;
  if not has_function_privilege('service_role','public.record_source_run_attestation(text[],text)','EXECUTE')
     or has_function_privilege('anon','public.record_source_run_attestation(text[],text)','EXECUTE')
     or has_function_privilege('authenticated','public.record_source_run_attestation(text[],text)','EXECUTE') then
    raise exception 'run-bound evidence writer grants are incorrect';
  end if;
  if has_table_privilege('service_role','public.sector_source_verification_evidence','INSERT') then
    raise exception 'service_role must not insert evidence rows directly';
  end if;
end
$privileges$;

insert into public.sector_source_runs(
 id,organization_id,source_registry_id,source_name,importer_key,status,started_at
) values (
 '223e4567-e89b-42d3-a456-426614174000',
 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
 '123e4567-e89b-42d3-a456-426614174000',
 'TED Europe public procurement Search API','ted','running',
 pg_catalog.clock_timestamp() - interval '1 minute'
);

set role service_role;
set request.jwt.claim.role = 'service_role';

do $forged$
declare
  v_fields text[] := array[
    '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000',
    'ted','TED Europe public procurement Search API',
    'https://api.ted.europa.eu/v3/notices/search','ted-notices-v1',repeat('a',64),
    '0','0','200','10','10','8','5','3','2','0',
    'abcdefghijklmnopqrstuv'
  ];
  v_now_ms bigint := floor(extract(epoch from pg_catalog.clock_timestamp()) * 1000)::bigint;
begin
  v_fields[11] := (v_now_ms - 3000)::text;
  v_fields[12] := (v_now_ms - 1000)::text;
  begin
    perform public.record_source_run_attestation(v_fields,repeat('0',64));
    raise exception 'forged signature was accepted';
  exception when insufficient_privilege then
    null;
  end;
end
$forged$;

do $signed_negative_cases$
declare
  v_fields text[] := array[
    '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000',
    'ted','TED Europe public procurement Search API',
    'https://api.ted.europa.eu/v3/notices/search','ted-notices-v1',repeat('a',64),
    '0','0','200','10','10','8','5','3','2','0',
    'abcdefghijklmnopqrstuv'
  ];
  v_now_ms bigint := floor(extract(epoch from pg_catalog.clock_timestamp()) * 1000)::bigint;
  v_signature text;
begin
  v_fields[11] := (v_now_ms - 3000)::text;
  v_fields[12] := (v_now_ms - 1000)::text;

  v_fields[8] := 'https://example.com/api';
  v_signature := public.test_source_run_attestation_signature(v_fields);
  begin
    perform public.record_source_run_attestation(v_fields,v_signature);
    raise exception 'signed but unapproved endpoint was accepted';
  exception when insufficient_privilege then null;
  end;

  v_fields[8] := 'https://api.ted.europa.eu/v3/notices/search';
  v_fields[3] := 'fe577b61-ce5a-4a47-9663-32cf9a19b2d8';
  v_signature := public.test_source_run_attestation_signature(v_fields);
  begin
    perform public.record_source_run_attestation(v_fields,v_signature);
    raise exception 'signed cross-tenant manifest was accepted';
  exception when sqlstate '55000' then null;
  end;

  v_fields[3] := 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7';
  v_fields[4] := '323e4567-e89b-42d3-a456-426614174000';
  v_signature := public.test_source_run_attestation_signature(v_fields);
  begin
    perform public.record_source_run_attestation(v_fields,v_signature);
    raise exception 'signed mismatched registry identity was accepted';
  exception when sqlstate '55000' then null;
  end;

  v_fields[4] := '123e4567-e89b-42d3-a456-426614174000';
  v_fields[11] := (v_now_ms - 90000000)::text;
  v_fields[12] := (v_now_ms - 89997000)::text;
  v_signature := public.test_source_run_attestation_signature(v_fields);
  begin
    perform public.record_source_run_attestation(v_fields,v_signature);
    raise exception 'stale signed manifest was accepted';
  exception when invalid_parameter_value then null;
  end;

  v_fields[11] := (v_now_ms - 3000)::text;
  v_fields[12] := (v_now_ms - 1000)::text;
  v_fields[13] := '503';
  v_signature := public.test_source_run_attestation_signature(v_fields);
  begin
    perform public.record_source_run_attestation(v_fields,v_signature);
    raise exception 'non-2xx signed response was accepted';
  exception when invalid_parameter_value then null;
  end;

  v_fields[13] := '200';
  v_fields[16] := '4';
  v_signature := public.test_source_run_attestation_signature(v_fields);
  begin
    perform public.record_source_run_attestation(v_fields,v_signature);
    raise exception 'inconsistent signed outcome counts were accepted';
  exception when invalid_parameter_value then null;
  end;
end
$signed_negative_cases$;

do $positive$
declare
  v_fields text[] := array[
    '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000',
    'ted','TED Europe public procurement Search API',
    'https://api.ted.europa.eu/v3/notices/search','ted-notices-v1',repeat('a',64),
    '0','0','200','10','10','8','5','3','2','0',
    'abcdefghijklmnopqrstuv'
  ];
  v_now_ms bigint := floor(extract(epoch from pg_catalog.clock_timestamp()) * 1000)::bigint;
begin
  v_fields[11] := (v_now_ms - 3000)::text;
  v_fields[12] := (v_now_ms - 1000)::text;
  perform public.record_source_run_attestation(
    v_fields,
    public.test_source_run_attestation_signature(v_fields)
  );
end
$positive$;

do $replay$
declare
  v_fields text[] := array[
    '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000',
    'ted','TED Europe public procurement Search API',
    'https://api.ted.europa.eu/v3/notices/search','ted-notices-v1',repeat('a',64),
    '0','0','200','10','10','8','5','3','2','0',
    'abcdefghijklmnopqrstuv'
  ];
  v_fetched_ms bigint;
  v_completed_ms bigint;
begin
  select floor(extract(epoch from fetched_at) * 1000)::bigint,
         floor(extract(epoch from completed_at) * 1000)::bigint
    into v_fetched_ms,v_completed_ms
    from public.sector_source_verification_evidence
   where source_run_id='223e4567-e89b-42d3-a456-426614174000';

  v_fields[11] := v_fetched_ms::text;
  v_fields[12] := v_completed_ms::text;
  begin
    perform public.record_source_run_attestation(
      v_fields,
      public.test_source_run_attestation_signature(v_fields)
    );
    raise exception 'attestation replay was accepted';
  exception when unique_violation then
    null;
  end;
end
$replay$;

reset role;

do $success_guard$
begin
  if (select count(*) from public.sector_source_verification_evidence
      where source_run_id='223e4567-e89b-42d3-a456-426614174000'
        and organization_id='fe577b61-ce5a-4a47-9663-32cf9a19b2d7'
        and source_registry_id='123e4567-e89b-42d3-a456-426614174000'
        and importer_key='ted'
        and http_status=200 and fetched_count=10 and parsed_count=10
        and candidate_count=8 and inserted_count=5 and duplicate_count=3
        and rejected_count=2 and error_count=0) <> 1 then
    raise exception 'signed evidence was not stored against the exact run and outcome';
  end if;

  begin
    update public.sector_source_runs
       set status='succeeded',fetched_count=10,candidate_count=8,
           inserted_count=4,duplicate_count=3,rejected_count=2,
           completed_at=pg_catalog.clock_timestamp()
     where id='223e4567-e89b-42d3-a456-426614174000';
    raise exception 'success guard accepted mismatched counts';
  exception when check_violation then
    null;
  end;

  update public.sector_source_runs
     set status='succeeded',fetched_count=10,candidate_count=8,
         inserted_count=5,duplicate_count=3,rejected_count=2,
         completed_at=pg_catalog.clock_timestamp()
   where id='223e4567-e89b-42d3-a456-426614174000';

  if (select status from public.sector_source_runs
      where id='223e4567-e89b-42d3-a456-426614174000') <> 'succeeded' then
    raise exception 'matching signed evidence did not permit successful finalization';
  end if;

  begin
    update public.sector_source_runs
       set inserted_count = 6
     where id='223e4567-e89b-42d3-a456-426614174000';
    raise exception 'successful source-run outcome counters were mutable';
  exception when sqlstate '55000' then
    null;
  end;
end
$success_guard$;

insert into public.sector_source_runs(
 id,organization_id,source_registry_id,source_name,importer_key,status,started_at
) values (
 '423e4567-e89b-42d3-a456-426614174000',
 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
 '123e4567-e89b-42d3-a456-426614174000',
 'TED Europe public procurement Search API','ted','running',
 pg_catalog.clock_timestamp() - interval '1 minute'
);

do $no_evidence$
begin
  begin
    update public.sector_source_runs set status='succeeded'
     where id='423e4567-e89b-42d3-a456-426614174000';
    raise exception 'run without evidence was marked succeeded';
  exception when check_violation then
    null;
  end;
end
$no_evidence$;

do $immutable$
begin
  begin
    update public.sector_source_verification_evidence
       set evidence_digest=repeat('b',64)
     where source_run_id='223e4567-e89b-42d3-a456-426614174000';
    raise exception 'evidence mutation was accepted';
  exception when sqlstate '55000' then
    null;
  end;
end
$immutable$;

insert into public.sector_source_runs(
 id,organization_id,source_registry_id,source_name,importer_key,status,started_at
) values (
 '523e4567-e89b-42d3-a456-426614174000',
 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
 null,
 'USTDA public trade leads','ustda','running',
 pg_catalog.clock_timestamp() - interval '1 minute'
);

-- Exercise the exact importer keys used by the other live, non-attested
-- discovery paths. These remain outside the TED/World Bank HMAC gate.
insert into public.sector_source_runs(
 id,organization_id,source_registry_id,source_name,importer_key,status,started_at
) values
 ('823e4567-e89b-42d3-a456-426614174000',
  'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',null,
  'Grants.gov public opportunities','grantsgov','running',
  pg_catalog.clock_timestamp() - interval '1 minute'),
 ('923e4567-e89b-42d3-a456-426614174000',
  'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',null,
  'Velora remote-work public feeds','remote_work','running',
  pg_catalog.clock_timestamp() - interval '1 minute'),
 ('a23e4567-e89b-42d3-a456-426614174000',
  'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',null,
  'African Development Bank procurement RSS','afdb_project_procurement_rss','running',
  pg_catalog.clock_timestamp() - interval '1 minute');

do $legacy_importer_success$
declare
  v_run record;
begin
  for v_run in
    select id,importer_key from public.sector_source_runs
     where id in (
       '523e4567-e89b-42d3-a456-426614174000',
       '823e4567-e89b-42d3-a456-426614174000',
       '923e4567-e89b-42d3-a456-426614174000',
       'a23e4567-e89b-42d3-a456-426614174000'
     )
     order by importer_key
  loop
    update public.sector_source_runs
       set status='succeeded', fetched_count=3, candidate_count=2,
           inserted_count=1, duplicate_count=1, rejected_count=1,
           error_count=0, completed_at=pg_catalog.clock_timestamp(),
           result_summary=jsonb_build_object('legacy_path_test',true,'importer',v_run.importer_key)
     where id=v_run.id;

    if not found or (select status from public.sector_source_runs where id=v_run.id) <> 'succeeded' then
      raise exception 'non-attested legacy success path was unexpectedly blocked for %',v_run.importer_key;
    end if;

    begin
      update public.sector_source_runs set inserted_count=2 where id=v_run.id;
      raise exception 'successful legacy source run was mutable for %',v_run.importer_key;
    exception when sqlstate '55000' then
      null;
    end;
  end loop;
end
$legacy_importer_success$;

do $protected_importer_insert_gate$
begin
  begin
    insert into public.sector_source_runs(
      id,organization_id,source_registry_id,source_name,importer_key,status,
      fetched_count,candidate_count,inserted_count,duplicate_count,rejected_count,error_count,
      started_at,completed_at
    ) values (
      '623e4567-e89b-42d3-a456-426614174000',
      'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
      '123e4567-e89b-42d3-a456-426614174000',
      'TED Europe public procurement Search API','ted','succeeded',
      1,1,1,0,0,0,pg_catalog.clock_timestamp()-interval '1 minute',pg_catalog.clock_timestamp()
    );
    raise exception 'direct TED success insert without attestation was accepted';
  exception when check_violation then null;
  end;

  begin
    insert into public.sector_source_runs(
      id,organization_id,source_registry_id,source_name,importer_key,status,
      fetched_count,candidate_count,inserted_count,duplicate_count,rejected_count,error_count,
      started_at,completed_at
    ) values (
      '723e4567-e89b-42d3-a456-426614174000',
      'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
      '323e4567-e89b-42d3-a456-426614174000',
      'World Bank Group Procurement Notice dataset','worldbank','succeeded',
      1,1,1,0,0,0,pg_catalog.clock_timestamp()-interval '1 minute',pg_catalog.clock_timestamp()
    );
    raise exception 'direct World Bank success insert without attestation was accepted';
  exception when check_violation then null;
  end;

  begin
    update public.sector_source_runs
       set importer_key='ustda',status='succeeded'
     where id='423e4567-e89b-42d3-a456-426614174000';
    raise exception 'TED run escaped attestation gate by changing importer_key';
  exception when check_violation then null;
  end;
end
$protected_importer_insert_gate$;

rollback;
