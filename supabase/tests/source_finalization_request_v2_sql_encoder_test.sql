\set ON_ERROR_STOP on
begin;
create extension if not exists pgtap with schema extensions;
select plan(17);

select is(velora_private.canonical_jsonb_v2('null'::jsonb), 'null', 'JSON null remains JSON null');
select is(velora_private.canonical_jsonb_v2('"null"'::jsonb), '"null"', 'JSON string null remains distinct');
select is(velora_private.canonical_jsonb_v2('{"z":1,"a":2}'::jsonb), '{"a":2,"z":1}', 'object keys use lexical ordering');
select is(velora_private.canonical_jsonb_v2('[3,1,2]'::jsonb), '[3,1,2]', 'array order is preserved');
select is(velora_private.canonical_jsonb_v2('{"outer":{"b":true,"a":false}}'::jsonb), '{"outer":{"a":false,"b":true}}', 'nested object keys are canonicalized');
select is(velora_private.canonical_jsonb_v2('"café ☃"'::jsonb), '"café ☃"', 'valid non-ASCII text is preserved');
select is(velora_private.canonical_jsonb_v2(pg_catalog.to_jsonb('a"b'::text)), '"a\"b"', 'quotes are JSON escaped');
select is(velora_private.canonical_jsonb_v2('0'::jsonb), '0', 'zero has canonical integer form');
select is(velora_private.canonical_jsonb_v2('-9007199254740991'::jsonb), '-9007199254740991', 'minimum safe integer accepted');
select is(velora_private.canonical_jsonb_v2('9007199254740991'::jsonb), '9007199254740991', 'maximum safe integer accepted');
select throws_ok($$select velora_private.canonical_jsonb_v2('1.25'::jsonb)$$, '22023', 'V2 canonical JSON numbers must be safe integers', 'fractional numbers rejected');

select throws_ok($$select velora_private.canonical_jsonb_v2('9007199254740992'::jsonb)$$, '22023', 'V2 canonical JSON numbers must be safe integers', 'unsafe integers rejected');

select is(velora_private.canonical_jsonb_v2('1.0'::jsonb), '1', 'decimal spelling of an integer canonicalizes to integer');
select is(velora_private.canonical_jsonb_v2('"😀"'::jsonb), '"😀"', 'supplementary-plane Unicode is preserved');
select is(velora_private.canonical_jsonb_v2('{"😀":1,"":2}'::jsonb), '{"":2,"😀":1}', 'object keys sort by UTF-8 bytes rather than UTF-16 code units');
select is(
  pg_catalog.encode(velora_private.frame_source_finalization_request_v2(array['é', 'x']), 'hex'),
  '56454c4f52412d534f555243452d46494e414c495a4154494f4e2d524551554553542d56320a323ac3a90a313a780a',
  'framing counts UTF-8 bytes and preserves the V2 domain separator'
);
select is(
  pg_catalog.encode(extensions.digest(velora_private.frame_source_finalization_request_v2(array['é', 'x']), 'sha256'), 'hex'),
  '03a6f7c67277ef54c44c234c95283b17162eb28523cd4ea163ccfc352a60c623',
  'framed request SHA-256 matches the fixed golden vector'
);
select * from finish();
rollback;
