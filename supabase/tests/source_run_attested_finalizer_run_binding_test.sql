\set ON_ERROR_STOP on
begin;
create extension if not exists pgtap with schema extensions;
select plan(5);

set role service_role;
set request.jwt.claim.role = 'service_role';

-- Manifest binds run A while the separate finalizer argument names run B.
-- Both wrappers must reject before attempting signature verification or appending evidence.
do $ted_run_binding$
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
  perform public.finalize_ted_import_run_attested(
   v_fields,repeat('0',64),'423e4567-e89b-42d3-a456-426614174000',
   '523e4567-e89b-42d3-a456-426614174000',pg_catalog.clock_timestamp(),
   null,0,0,0,'completed',pg_catalog.clock_timestamp(),10,8,5,3,2,'{}'::jsonb
  );
  raise exception 'TED wrapper accepted a manifest for a different run';
 exception when invalid_parameter_value then
  null;
 end;
end
$ted_run_binding$;

do $ted_lower_bound$
declare
 v_fields text[] := array_fill('x'::text, ARRAY[21], ARRAY[0]);
begin
 begin
  perform public.finalize_ted_import_run_attested(
   v_fields,repeat('0',64),'423e4567-e89b-42d3-a456-426614174000',
   '523e4567-e89b-42d3-a456-426614174000',pg_catalog.clock_timestamp(),
   null,0,0,0,'completed',pg_catalog.clock_timestamp(),10,8,5,3,2,'{}'::jsonb
  );
  raise exception 'TED wrapper accepted a non-1-based manifest';
 exception when invalid_parameter_value then
  null;
 end;
end
$ted_lower_bound$;

do $worldbank_run_binding$
declare
 v_fields text[] := array[
  '1','test-key-2026-01','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
  '323e4567-e89b-42d3-a456-426614174000','223e4567-e89b-42d3-a456-426614174000',
  'worldbank','World Bank Group Procurement Notice dataset',
  'https://search.worldbank.org/api/v2/procnotices','worldbank-procnotices-v1',repeat('a',64),
  '1798286400000','1798286403000','200','10','10','8','5','3','2','0',
  'abcdefghijklmnopqrstuv'
 ];
begin
 begin
  perform public.finalize_worldbank_import_run_attested(
   v_fields,repeat('0',64),'423e4567-e89b-42d3-a456-426614174000',
   '[]'::jsonb,10,8,5,3,2,'{}'::jsonb
  );
  raise exception 'World Bank wrapper accepted a manifest for a different run';
 exception when invalid_parameter_value then
  null;
 end;
end
$worldbank_run_binding$;

reset role;
select ok(true,'TED wrapper rejects non-1-based manifest arrays');
select is((select count(*) from public.sector_source_verification_evidence
 where source_run_id='223e4567-e89b-42d3-a456-426614174000'),0::bigint,
 'mismatched TED wrapper call appended no evidence for manifest run A');
select is((select count(*) from public.sector_source_verification_evidence
 where source_run_id='423e4567-e89b-42d3-a456-426614174000'),0::bigint,
 'mismatched wrapper calls appended no evidence for finalizer run B');
select is((select prosecdef from pg_catalog.pg_proc
 where oid='public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamp with time zone,text,integer,bigint,bigint,text,timestamp with time zone,integer,integer,integer,integer,integer,jsonb)'::regprocedure),true,
 'TED run-binding wrapper remains SECURITY DEFINER');
select is((select prosecdef from pg_catalog.pg_proc
 where oid='public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb)'::regprocedure),true,
 'World Bank run-binding wrapper remains SECURITY DEFINER');
do $fail_on_pgtap$
declare
 v_failure text;
begin
 for v_failure in
  select finish from finish()
 loop
  if v_failure like '# Looks like you failed%' then
   raise exception 'pgTAP assertions failed: %',v_failure;
  end if;
 end loop;
end
$fail_on_pgtap$;
rollback;
