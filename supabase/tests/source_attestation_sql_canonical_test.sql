\\set ON_ERROR_STOP on
begin;

do $assert$
declare
  v_actual bytea;
  v_expected text := 'VELORA-SOURCE-RUN-ATTESTATION-V1
1:1
16:test-key-2026-01
36:fe577b61-ce5a-4a47-9663-32cf9a19b2d7
36:123e4567-e89b-42d3-a456-426614174000
36:223e4567-e89b-42d3-a456-426614174000
3:ted
19:TED — procurement
43:https://api.ted.europa.eu/v3/notices/search
14:ted-notices-v1
64:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
13:1798286400000
13:1798286403000
3:200
2:21
2:20
2:18
2:12
1:3
1:2
1:1
22:abcdefghijklmnopqrstuv
';
begin
  v_actual := velora_private.canonical_source_run_manifest(array[
    '1',
    'test-key-2026-01',
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000',
    '223e4567-e89b-42d3-a456-426614174000',
    'ted',
    'TED — procurement',
    'https://api.ted.europa.eu/v3/notices/search',
    'ted-notices-v1',
    repeat('a',64),
    '1798286400000',
    '1798286403000',
    '200',
    '21',
    '20',
    '18',
    '12',
    '3',
    '2',
    '1',
    'abcdefghijklmnopqrstuv'
  ]::text[]);

  if pg_catalog.octet_length(v_actual) <> 437 then
    raise exception 'SQL V1 canonical byte length mismatch: %', pg_catalog.octet_length(v_actual);
  end if;
  if v_actual is distinct from pg_catalog.convert_to(v_expected, 'UTF8') then
    raise exception 'SQL V1 canonical bytes differ from the independent TypeScript golden vector';
  end if;

  begin
    perform velora_private.canonical_source_run_manifest(array['too','few']::text[]);
    raise exception 'SQL encoder accepted an invalid field count';
  exception when invalid_parameter_value then null;
  end;

  begin
    perform velora_private.canonical_source_run_manifest(array[
      '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
      '123e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000',
      'ted','TED — procurement','https://api.ted.europa.eu/v3/notices/search',
      'ted-notices-v1',repeat('a',64),'1798286400000','1798286403000','200',
      '21','20','18','12','3','2',null,'abcdefghijklmnopqrstuv'
    ]::text[]);
    raise exception 'SQL encoder accepted a NULL manifest field';
  exception when invalid_parameter_value then null;
  end;

  if has_function_privilege('anon','velora_private.canonical_source_run_manifest(text[])','EXECUTE')
    or has_function_privilege('authenticated','velora_private.canonical_source_run_manifest(text[])','EXECUTE')
    or has_function_privilege('service_role','velora_private.canonical_source_run_manifest(text[])','EXECUTE') then
    raise exception 'API roles must not execute the private canonical encoder';
  end if;
end
$assert$;

rollback;
