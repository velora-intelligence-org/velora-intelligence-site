\set ON_ERROR_STOP on
-- Apply migration against the disposable production-shaped fixture.
\ir ../migrations/20261226234500_make_global_discovery_run_history_append_only.sql

do $privileges$
begin
  if has_table_privilege('authenticated','public.global_discovery_run_history','UPDATE')
     or has_table_privilege('authenticated','public.global_discovery_run_history','DELETE')
     or has_table_privilege('authenticated','public.global_discovery_run_history','TRUNCATE')
     or has_table_privilege('service_role','public.global_discovery_run_history','UPDATE')
     or has_table_privilege('service_role','public.global_discovery_run_history','DELETE')
     or has_table_privilege('service_role','public.global_discovery_run_history','TRUNCATE') then
    raise exception 'FAIL: a runtime role retains run-history mutation privileges';
  end if;
  if not has_table_privilege('authenticated','public.global_discovery_run_history','SELECT')
     or not has_table_privilege('authenticated','public.global_discovery_run_history','INSERT')
     or not has_table_privilege('service_role','public.global_discovery_run_history','INSERT') then
    raise exception 'FAIL: required append/read privileges were removed';
  end if;
  if exists(select 1 from pg_policies where schemaname='public'
    and tablename='global_discovery_run_history' and cmd in ('UPDATE','DELETE','ALL')) then
    raise exception 'FAIL: mutable run-history RLS policy remains';
  end if;
end $privileges$;

-- Exercise the exact trigger pattern already installed in production. A
-- second terminal update must not attempt to UPDATE immutable history.
create trigger sector_source_runs_sync_global_history
after insert or update on public.sector_source_runs
for each row execute function public.sync_sector_source_run_to_global_history();

set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
insert into public.global_discovery_run_history(
 organization_id,created_by,source_code,run_status,result_count
) values(
 '11111111-1111-4111-8111-111111111111',
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','manual_test','success',1
);
do $member$
declare v_id uuid;
begin
 select id into v_id from public.global_discovery_run_history
 where source_code='manual_test';
 if v_id is null then raise exception 'FAIL: member cannot read inserted run history'; end if;
 begin
  update public.global_discovery_run_history set run_status='failed' where id=v_id;
  raise exception 'FAIL: member updated immutable run history';
 exception when insufficient_privilege then null;
 end;
 begin
  delete from public.global_discovery_run_history where id=v_id;
  raise exception 'FAIL: member deleted immutable run history';
 exception when insufficient_privilege then null;
 end;
 begin
  execute 'truncate table public.global_discovery_run_history';
  raise exception 'FAIL: member truncated run history';
 exception when insufficient_privilege then null;
 end;
end $member$;
reset role;

set role service_role;
insert into public.global_discovery_run_history(
 organization_id,source_code,run_status,result_count
) values('11111111-1111-4111-8111-111111111111','trusted_worker','success',2);
do $worker$
begin
 begin
  update public.global_discovery_run_history set run_status='failed' where source_code='trusted_worker';
  raise exception 'FAIL: service_role updated immutable run history';
 exception when insufficient_privilege then null;
 end;
 begin
  delete from public.global_discovery_run_history where source_code='trusted_worker';
  raise exception 'FAIL: service_role deleted immutable run history';
 exception when insufficient_privilege then null;
 end;
end $worker$;

insert into public.sector_source_runs(
 id,organization_id,status,importer_key,source_name,candidate_count,duplicate_count,created_at
) values(
 '22222222-2222-4222-8222-222222222222',
 '11111111-1111-4111-8111-111111111111',
 'succeeded','fixture_importer','Fixture source',3,0,now()
);
update public.sector_source_runs
set duplicate_count=1
where id='22222222-2222-4222-8222-222222222222';
do $trigger_check$
begin
 if (select count(*) from public.global_discovery_run_history
     where id='22222222-2222-4222-8222-222222222222') <> 1 then
   raise exception 'FAIL: repeated source-run update duplicated or lost immutable history';
 end if;
 if (select result_count from public.global_discovery_run_history
     where id='22222222-2222-4222-8222-222222222222') <> 3 then
   raise exception 'FAIL: first terminal snapshot was not preserved';
 end if;
end $trigger_check$;
reset role;

select 'PASS: append-only history preserves manual writes and scheduled source-run trigger compatibility' as result;
