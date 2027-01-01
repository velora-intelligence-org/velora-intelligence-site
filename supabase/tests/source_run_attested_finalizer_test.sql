begin;
create extension if not exists pgtap with schema extensions;
select plan(10);
select is(pg_catalog.has_function_privilege('service_role','public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamp with time zone,text,integer,bigint,bigint,text,timestamp with time zone,integer,integer,integer,integer,integer,jsonb)','EXECUTE'),true,'service_role can execute the attested TED finalizer');
select is(pg_catalog.has_function_privilege('anon','public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamp with time zone,text,integer,bigint,bigint,text,timestamp with time zone,integer,integer,integer,integer,integer,jsonb)','EXECUTE'),false,'anon cannot execute the attested TED finalizer');
select is(pg_catalog.has_function_privilege('authenticated','public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb)','EXECUTE'),false,'authenticated cannot execute the attested World Bank finalizer');
select is(pg_catalog.has_function_privilege('service_role','public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb)','EXECUTE'),true,'service_role can execute the attested World Bank finalizer');
select is((select prosecdef from pg_catalog.pg_proc where oid='public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamp with time zone,text,integer,bigint,bigint,text,timestamp with time zone,integer,integer,integer,integer,integer,jsonb)'::regprocedure),true,'TED wrapper is SECURITY DEFINER');
select is((select prosecdef from pg_catalog.pg_proc where oid='public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb)'::regprocedure),true,'World Bank wrapper is SECURITY DEFINER');

set role service_role;
set request.jwt.claim.role = 'service_role';
select throws_ok(
 $query$select public.finalize_ted_import_run_attested(
  array['1','test-key','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','123e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000','ted','TED Europe public procurement Search API','https://api.ted.europa.eu/v3/notices/search','ted-notices-v1',repeat('a',64),'1798286400000','1798286403000','200','10','10','8','5','3','2','0','abcdefghijklmnopqrstuv']::text[],
  repeat('0',64),
  '423e4567-e89b-42d3-a456-426614174000',
  '523e4567-e89b-42d3-a456-426614174000',
  '2026-12-26T12:00:00Z','next',1,1,1,'running',null,1,1,1,0,0,'{}'::jsonb
 )$query$,
 '22023','attestation manifest run ID must match finalizer run ID',
 'TED wrapper rejects a manifest bound to a different run before HMAC verification'
);
select is((select count(*)::integer from public.sector_source_verification_evidence
 where source_run_id='223e4567-e89b-42d3-a456-426614174000'),0,
 'TED run mismatch appends no evidence');
select throws_ok(
 $query$select public.finalize_worldbank_import_run_attested(
  array['1','test-key','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','323e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000','worldbank','World Bank Group Procurement Notice dataset','https://search.worldbank.org/api/v2/procnotices','worldbank-procnotices-v1',repeat('a',64),'1798286400000','1798286403000','200','10','10','8','5','3','2','0','abcdefghijklmnopqrstuv']::text[],
  repeat('0',64),
  '423e4567-e89b-42d3-a456-426614174000',
  '[]'::jsonb,0,0,0,0,0,'{}'::jsonb
 )$query$,
 '22023','attestation manifest run ID must match finalizer run ID',
 'World Bank wrapper rejects a manifest bound to a different run before HMAC verification'
);
select is((select count(*)::integer from public.sector_source_verification_evidence
 where source_run_id='223e4567-e89b-42d3-a456-426614174000'),0,
 'World Bank run mismatch appends no evidence');
reset role;

select * from finish();
rollback;
