begin;
create extension if not exists pgtap with schema extensions;
select plan(34);
select is(pg_catalog.has_function_privilege('anon','public.finalize_ted_import_run(uuid,uuid,timestamp with time zone,text,integer,bigint,bigint,text,timestamp with time zone,integer,integer,integer,integer,integer,jsonb)','EXECUTE'),false,'anon cannot execute TED finalizer');
select is(pg_catalog.has_function_privilege('authenticated','public.finalize_worldbank_import_run(uuid,jsonb,integer,integer,integer,integer,integer,jsonb)','EXECUTE'),false,'authenticated cannot execute World Bank finalizer');
select is(pg_catalog.has_function_privilege('service_role','public.finalize_ted_import_run(uuid,uuid,timestamp with time zone,text,integer,bigint,bigint,text,timestamp with time zone,integer,integer,integer,integer,integer,jsonb)','EXECUTE'),true,'service_role can execute TED finalizer');
select is(pg_catalog.has_function_privilege('service_role','public.finalize_worldbank_import_run(uuid,jsonb,integer,integer,integer,integer,integer,jsonb)','EXECUTE'),true,'service_role can execute World Bank finalizer');
select is((select prosecdef from pg_proc where proname='finalize_ted_import_run'),true,'TED finalizer is SECURITY DEFINER');
select is((select prosecdef from pg_proc where proname='finalize_worldbank_import_run'),true,'World Bank finalizer is SECURITY DEFINER');
select ok((select proconfig @> array['search_path=""'] from pg_proc where proname='finalize_ted_import_run'),'TED finalizer pins empty search_path');
select ok((select proconfig @> array['search_path=""'] from pg_proc where proname='finalize_worldbank_import_run'),'World Bank finalizer pins empty search_path');
select throws_ok($query$select public.finalize_ted_import_run(null,null,null,null,0,0,0,'running',null,0,0,0,0,0,'{}'::jsonb)$query$,'42501','service_role is required','TED finalizer rejects non-service invocation');
select throws_ok($query$select public.finalize_worldbank_import_run(null,'[]'::jsonb,0,0,0,0,0,'{}'::jsonb)$query$,'42501','service_role is required','World Bank finalizer rejects non-service invocation');
select pg_catalog.set_config('request.jwt.claim.role','service_role',true);
insert into public.sector_source_registry(organization_id,source_name,source_url,enabled,rights_status,health_status)
values('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','TED Europe public procurement Search API','https://api.ted.europa.eu/v3/notices/search',true,'open_data','degraded');
insert into public.sector_source_registry(organization_id,source_name,source_url,enabled,rights_status,health_status)
values('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','World Bank Group Procurement Notice dataset','https://search.worldbank.org/api/v2/procnotices',true,'open_data','degraded');
insert into public.sector_source_runs(id,organization_id,source_name,importer_key,status)
values('10000000-0000-0000-0000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','TED Europe public procurement Search API','ted','running');
insert into public.ted_iteration_state(id,organization_id,source_name,status,updated_at)
values('20000000-0000-0000-0000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','TED Europe public procurement Search API','running','2026-12-26T10:00:00Z');
select ok((public.finalize_ted_import_run(
 '10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','2026-12-26T10:00:00Z',
 'next-token',2,20,100,'running',null,10,8,5,3,2,'{"query":"fixture"}'::jsonb)->>'idempotent')::boolean=false,'TED finalizer commits all three records');
select is((select health_status from public.sector_source_registry where source_name='TED Europe public procurement Search API'),'healthy','TED registry health committed');
select is((select iteration_next_token from public.ted_iteration_state where id='20000000-0000-0000-0000-000000000001'),'next-token','TED cursor committed');
select is((select status from public.sector_source_runs where id='10000000-0000-0000-0000-000000000001'),'succeeded','TED run marked succeeded');
select is((public.finalize_ted_import_run(
 '10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','2026-12-26T10:00:00Z',
 'next-token',2,20,100,'running',null,10,8,5,3,2,'{"query":"fixture"}'::jsonb)->>'idempotent')::boolean,true,'TED finalizer retry is idempotent');
insert into public.sector_source_runs(id,organization_id,source_name,importer_key,status)
values('30000000-0000-0000-0000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','World Bank Group Procurement Notice dataset','worldbank','running');
insert into public.sector_opportunities(organization_id,sector,opportunity_type,title,source_name,source_url,source_record_id,duplicate_key)
values('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector','World Bank test','Atomic Procurement Test','World Bank Group Procurement Notice dataset','https://projects.worldbank.org/en/projects-operations/procurement-detail/WB-ATOMIC-1','WB-ATOMIC-1','WB:ATOMIC:1');
select is((public.finalize_worldbank_import_run(
 '30000000-0000-0000-0000-000000000001',
 '[{"id":"WB-ATOMIC-1","title":"Atomic Procurement Test","source_url":"https://projects.worldbank.org/en/projects-operations/procurement-detail/WB-ATOMIC-1"}]'::jsonb,
 1,1,1,0,0,'{"window_records":1}'::jsonb)->>'source_verified_count')::integer,1,'World Bank provenance and run success finalize together');
select is((select status from public.sector_source_runs where id='30000000-0000-0000-0000-000000000001'),'succeeded','World Bank run is marked succeeded');
select is((select health_status from public.sector_source_registry where source_name='World Bank Group Procurement Notice dataset'),'healthy','World Bank successful finalization recovers degraded source health atomically');
select is((select source_verified from public.sector_opportunities where source_record_id='WB-ATOMIC-1'),true,'World Bank provenance is committed');
select is((select eligibility_status from public.sector_opportunities where source_record_id='WB-ATOMIC-1'),'unassessed','World Bank finalization does not assert eligibility');
update public.sector_source_registry set enabled=false where source_name='World Bank Group Procurement Notice dataset';
insert into public.sector_source_runs(id,organization_id,source_name,importer_key,status)
values('30000000-0000-0000-0000-000000000003','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','World Bank Group Procurement Notice dataset','worldbank','running');
insert into public.sector_opportunities(organization_id,sector,opportunity_type,title,source_name,source_url,source_record_id,duplicate_key)
values('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector','World Bank test','Disabled Gate Test','World Bank Group Procurement Notice dataset','https://projects.worldbank.org/en/projects-operations/procurement-detail/WB-DISABLED-1','WB-DISABLED-1','WB:DISABLED:1');
select throws_ok($query$select public.finalize_worldbank_import_run(
 '30000000-0000-0000-0000-000000000003',
 '[{"id":"WB-DISABLED-1","title":"Disabled Gate Test","source_url":"https://projects.worldbank.org/en/projects-operations/procurement-detail/WB-DISABLED-1"}]'::jsonb,
 1,1,1,0,0,'{"window_records":1}'::jsonb)$query$,'55000','World Bank registry permission gate is disabled, restricted, or mismatched','World Bank finalizer rejects disabled registry');
select is((select status from public.sector_source_runs where id='30000000-0000-0000-0000-000000000003'),'running','disabled registry leaves World Bank run unchanged');
select is((select source_verified from public.sector_opportunities where source_record_id='WB-DISABLED-1'),false,'disabled registry cannot create provenance');

update public.sector_source_registry set enabled=true, rights_status='restricted' where source_name='World Bank Group Procurement Notice dataset';
insert into public.sector_source_runs(id,organization_id,source_name,importer_key,status)
values('30000000-0000-0000-0000-000000000004','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','World Bank Group Procurement Notice dataset','worldbank','running');
insert into public.sector_opportunities(organization_id,sector,opportunity_type,title,source_name,source_url,source_record_id,duplicate_key)
values('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector','World Bank test','Restricted Gate Test','World Bank Group Procurement Notice dataset','https://projects.worldbank.org/en/projects-operations/procurement-detail/WB-RESTRICTED-1','WB-RESTRICTED-1','WB:RESTRICTED:1');
select throws_ok($query$select public.finalize_worldbank_import_run(
 '30000000-0000-0000-0000-000000000004',
 '[{"id":"WB-RESTRICTED-1","title":"Restricted Gate Test","source_url":"https://projects.worldbank.org/en/projects-operations/procurement-detail/WB-RESTRICTED-1"}]'::jsonb,
 1,1,1,0,0,'{"window_records":1}'::jsonb)$query$,'55000','World Bank registry permission gate is disabled, restricted, or mismatched','World Bank finalizer rejects restricted rights');
select is((select status from public.sector_source_runs where id='30000000-0000-0000-0000-000000000004'),'running','restricted rights leaves World Bank run unchanged');
select is((select source_verified from public.sector_opportunities where source_record_id='WB-RESTRICTED-1'),false,'restricted rights cannot create provenance');

select is((public.finalize_worldbank_import_run(
 '30000000-0000-0000-0000-000000000001',
 '[{"id":"WB-ATOMIC-1","title":"Atomic Procurement Test","source_url":"https://projects.worldbank.org/en/projects-operations/procurement-detail/WB-ATOMIC-1"}]'::jsonb,
 1,1,1,0,0,'{"window_records":1}'::jsonb)->>'idempotent')::boolean,true,'World Bank finalizer retry is idempotent');

update public.sector_source_registry
set enabled=true, rights_status='open_data'
where source_name='World Bank Group Procurement Notice dataset';

create function public.fail_finalizer_success_update() returns trigger language plpgsql as $trigger$
begin
 if new.id in (
   '30000000-0000-0000-0000-000000000002'::uuid,
   '40000000-0000-0000-0000-000000000001'::uuid
 ) and new.status='succeeded' then
  raise exception 'fixture run ledger failure';
 end if;
 return new;
end $trigger$;
create trigger fail_finalizer_success_update before update on public.sector_source_runs
for each row execute function public.fail_finalizer_success_update();
insert into public.sector_source_runs(id,organization_id,source_name,importer_key,status)
values('30000000-0000-0000-0000-000000000002','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','World Bank Group Procurement Notice dataset','worldbank','running');
insert into public.sector_opportunities(organization_id,sector,opportunity_type,title,source_name,source_url,source_record_id,duplicate_key)
values('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector','World Bank test','Rollback Procurement Test','World Bank Group Procurement Notice dataset','https://projects.worldbank.org/en/projects-operations/procurement-detail/WB-ROLLBACK-1','WB-ROLLBACK-1','WB:ROLLBACK:1');
select throws_ok($query$select public.finalize_worldbank_import_run(
 '30000000-0000-0000-0000-000000000002',
 '[{"id":"WB-ROLLBACK-1","title":"Rollback Procurement Test","source_url":"https://projects.worldbank.org/en/projects-operations/procurement-detail/WB-ROLLBACK-1"}]'::jsonb,
 1,1,1,0,0,'{"window_records":1}'::jsonb)$query$,'P0001','fixture run ledger failure','World Bank finalizer propagates a later ledger failure');
select is((select source_verified from public.sector_opportunities where source_record_id='WB-ROLLBACK-1'),false,'provenance rolls back when run finalization fails');
select is((select status from public.sector_source_runs where id='30000000-0000-0000-0000-000000000002'),'running','run remains running after transaction rollback');


update public.sector_source_registry set health_status='degraded'
where source_name='TED Europe public procurement Search API';
insert into public.sector_source_runs(id,organization_id,source_name,importer_key,status)
values('40000000-0000-0000-0000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','TED Europe public procurement Search API','ted','running');
insert into public.ted_iteration_state(id,organization_id,source_name,status,updated_at,iteration_next_token,pages_fetched,notices_fetched)
values('50000000-0000-0000-0000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','TED Europe public procurement Search API','running','2026-12-26T11:00:00Z','prior-token',1,2);
select throws_ok($query$select public.finalize_ted_import_run(
 '40000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001','2026-12-26T11:00:00Z',
 'rollback-token',9,90,900,'completed','2026-12-26T11:10:00Z',10,8,5,3,2,'{"query":"rollback"}'::jsonb)$query$,
 'P0001','fixture run ledger failure','TED finalizer propagates a later ledger failure');
select is((select health_status from public.sector_source_registry where source_name='TED Europe public procurement Search API'),'degraded','TED registry health rolls back when run finalization fails');
select is((select iteration_next_token from public.ted_iteration_state where id='50000000-0000-0000-0000-000000000001'),'prior-token','TED cursor rolls back when run finalization fails');
select is((select status from public.sector_source_runs where id='40000000-0000-0000-0000-000000000001'),'running','TED run remains running after transaction rollback');

select * from finish();
rollback;
