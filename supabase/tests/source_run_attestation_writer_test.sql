\set ON_ERROR_STOP on
begin;

-- Test-only key; this value is never provisioned in a live environment.
insert into velora_private.source_attestation_keys
  (key_id,key_material,enabled,not_before,not_after)
values
  ('test-key-2026-01',pg_catalog.decode(repeat('11',32),'hex'),true,
   '2026-01-01T00:00:00Z','2028-01-01T00:00:00Z');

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
 '2026-12-26T12:00:00Z'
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
    '1798286400000','1798286403000','200','10','10','8','5','3','2','0',
    'abcdefghijklmnopqrstuv'
  ];
begin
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
    '1798286400000','1798286403000','200','10','10','8','5','3','2','0',
    'abcdefghijklmnopqrstuv'
  ];
begin
  v_fields[8] := 'https://example.com/api';
  begin
    perform public.record_source_run_attestation(v_fields,'b52d838e0d15b0ca122ace74df3d099ebc394b20da0cfc15395fedc6efc16592');
    raise exception 'signed but unapproved endpoint was accepted';
  exception when insufficient_privilege then null;
  end;

  v_fields[8] := 'https://api.ted.europa.eu/v3/notices/search';
  v_fields[3] := 'fe577b61-ce5a-4a47-9663-32cf9a19b2d8';
  begin
    perform public.record_source_run_attestation(v_fields,'ca13bc0baaed3f5d32476bca047fc1328eec8ed0d6947701e32ae14b005a5408');
    raise exception 'signed cross-tenant manifest was accepted';
  exception when sqlstate '55000' then null;
  end;

  v_fields[3] := 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7';
  v_fields[4] := '323e4567-e89b-42d3-a456-426614174000';
  begin
    perform public.record_source_run_attestation(v_fields,'36aeed83574da356872189599199693d9991eb557890fe138cce3fafb4deb408');
    raise exception 'signed mismatched registry identity was accepted';
  exception when sqlstate '55000' then null;
  end;

  v_fields[4] := '123e4567-e89b-42d3-a456-426614174000';
  v_fields[11] := '1798200000000';
  v_fields[12] := '1798200003000';
  begin
    perform public.record_source_run_attestation(v_fields,'4001622a8b10d45cbd56cb4d1d1239dbf829b7e6e4ab71c0975fc7247db43201');
    raise exception 'stale signed manifest was accepted';
  exception when invalid_parameter_value then null;
  end;

  v_fields[11] := '1798286400000';
  v_fields[12] := '1798286403000';
  v_fields[13] := '503';
  begin
    perform public.record_source_run_attestation(v_fields,'5f1eee86d697c4cd7d685d0908d84d626be9fadeee3736f168dbe07762cf239c');
    raise exception 'non-2xx signed response was accepted';
  exception when invalid_parameter_value then null;
  end;

  v_fields[13] := '200';
  v_fields[16] := '4';
  begin
    perform public.record_source_run_attestation(v_fields,'ce7113b93cd560bdcd086f034a94e052534434e74ae36b4aa2e26a017ee12aad');
    raise exception 'inconsistent signed outcome counts were accepted';
  exception when invalid_parameter_value then null;
  end;
end
$signed_negative_cases$;

select public.record_source_run_attestation(
  array[
    '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000',
    'ted','TED Europe public procurement Search API',
    'https://api.ted.europa.eu/v3/notices/search','ted-notices-v1',repeat('a',64),
    '1798286400000','1798286403000','200','10','10','8','5','3','2','0',
    'abcdefghijklmnopqrstuv'
  ]::text[],
  '1103ecd12b5233d8e806e729ca11f57a5daf42b5c67a62487e01552943cac5d7'
) as evidence_id \gset

do $replay$
declare
  v_fields text[] := array[
    '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000',
    'ted','TED Europe public procurement Search API',
    'https://api.ted.europa.eu/v3/notices/search','ted-notices-v1',repeat('a',64),
    '1798286400000','1798286403000','200','10','10','8','5','3','2','0',
    'abcdefghijklmnopqrstuv'
  ];
begin
  begin
    perform public.record_source_run_attestation(
      v_fields,'1103ecd12b5233d8e806e729ca11f57a5daf42b5c67a62487e01552943cac5d7'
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
        and attestation_signature='1103ecd12b5233d8e806e729ca11f57a5daf42b5c67a62487e01552943cac5d7'
        and http_status=200 and fetched_count=10 and parsed_count=10
        and candidate_count=8 and inserted_count=5 and duplicate_count=3
        and rejected_count=2 and error_count=0) <> 1 then
    raise exception 'signed evidence was not stored against the exact run and outcome';
  end if;

  begin
    update public.sector_source_runs
       set status='succeeded',fetched_count=10,candidate_count=8,
           inserted_count=4,duplicate_count=3,rejected_count=2,
           completed_at='2026-12-26T12:00:03Z'
     where id='223e4567-e89b-42d3-a456-426614174000';
    raise exception 'success guard accepted mismatched counts';
  exception when check_violation then
    null;
  end;

  update public.sector_source_runs
     set status='succeeded',fetched_count=10,candidate_count=8,
         inserted_count=5,duplicate_count=3,rejected_count=2,
         completed_at='2026-12-26T12:00:03Z'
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
 '2026-12-26T12:00:00Z'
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

rollback;
