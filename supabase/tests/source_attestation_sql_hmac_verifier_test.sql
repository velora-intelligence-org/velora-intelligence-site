\set ON_ERROR_STOP on
begin;

-- Deterministic test-only key. Never use this value in a deployed environment.
insert into velora_private.source_attestation_keys
  (key_id, key_material, enabled, not_before, not_after)
values
  ('test-key-2026-01', pg_catalog.decode(repeat('11',32),'hex'), true,
   '2026-01-01T00:00:00Z', '2028-01-01T00:00:00Z');

do $assert$
declare
  v_fields text[] := array[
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
  ];
  v_signature constant text := 'd70ced72a57a5acd7abfd24357b81b7d26391545147c8e32ea2eee80d8e01b20';
begin
  if has_table_privilege('service_role','velora_private.source_attestation_keys','SELECT')
     or has_table_privilege('service_role','velora_private.source_attestation_keys','INSERT')
     or has_table_privilege('anon','velora_private.source_attestation_keys','SELECT')
     or has_table_privilege('authenticated','velora_private.source_attestation_keys','SELECT') then
    raise exception 'API roles must not read or mutate private HMAC key rows';
  end if;
  if has_function_privilege('anon','velora_private.verify_source_run_attestation(text,text[],text)','EXECUTE')
     or has_function_privilege('authenticated','velora_private.verify_source_run_attestation(text,text[],text)','EXECUTE') then
    raise exception 'Only service_role may invoke the private verifier';
  end if;
  if not has_function_privilege('service_role','velora_private.verify_source_run_attestation(text,text[],text)','EXECUTE') then
    raise exception 'service_role must be able to invoke the verification-only function';
  end if;
end
$assert$;

set role service_role;
set request.jwt.claim.role = 'service_role';
do $verify$
declare
  v_fields text[] := array[
    '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000',
    'ted','TED — procurement','https://api.ted.europa.eu/v3/notices/search',
    'ted-notices-v1',repeat('a',64),'1798286400000','1798286403000','200',
    '21','20','18','12','3','2','1','abcdefghijklmnopqrstuv'
  ];
  v_signature constant text := 'd70ced72a57a5acd7abfd24357b81b7d26391545147c8e32ea2eee80d8e01b20';
begin
  if not velora_private.verify_source_run_attestation('test-key-2026-01',v_fields,v_signature) then
    raise exception 'Valid independent TypeScript HMAC golden vector did not verify in SQL';
  end if;
  v_fields[16] := '19';
  if velora_private.verify_source_run_attestation('test-key-2026-01',v_fields,v_signature) then
    raise exception 'Modified manifest unexpectedly verified';
  end if;
  if velora_private.verify_source_run_attestation('missing-key',v_fields,v_signature) then
    raise exception 'Unknown key unexpectedly verified';
  end if;
  if velora_private.verify_source_run_attestation('test-key-2026-01',v_fields,'not-hex') then
    raise exception 'Malformed signature unexpectedly verified';
  end if;
end
$verify$;
reset role;

-- Disabled and expired keys must not verify even with a correct signature.
insert into velora_private.source_attestation_keys
  (key_id,key_material,enabled,not_before,not_after)
values
  ('disabled-test-key',pg_catalog.decode(repeat('11',32),'hex'),false,
   '2026-01-01T00:00:00Z','2028-01-01T00:00:00Z'),
  ('expired-test-key',pg_catalog.decode(repeat('11',32),'hex'),true,
   '2020-01-01T00:00:00Z','2021-01-01T00:00:00Z');

do $negative$
declare
  v_fields text[] := array[
    '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000',
    'ted','TED — procurement','https://api.ted.europa.eu/v3/notices/search',
    'ted-notices-v1',repeat('a',64),'1798286400000','1798286403000','200',
    '21','20','18','12','3','2','1','abcdefghijklmnopqrstuv'
  ];
  v_signature constant text := 'd70ced72a57a5acd7abfd24357b81b7d26391545147c8e32ea2eee80d8e01b20';
begin
  if velora_private.verify_source_run_attestation('disabled-test-key',v_fields,v_signature) then
    raise exception 'Disabled key unexpectedly verified';
  end if;
  if velora_private.verify_source_run_attestation('expired-test-key',v_fields,v_signature) then
    raise exception 'Expired key unexpectedly verified';
  end if;
end
$negative$;

rollback;
