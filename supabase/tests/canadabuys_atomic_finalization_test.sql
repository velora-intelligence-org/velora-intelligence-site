\set ON_ERROR_STOP on
do $roles$
begin
 if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
 if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
 if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
end
$roles$;
create schema if not exists auth;
create or replace function auth.role() returns text language sql stable as $$
 select nullif(current_setting('request.jwt.claim.role',true),'')
$$;

create table public.velora_global_source_intake(
 id uuid primary key,organization_id uuid not null,source_name text not null,source_url text not null,
 status text not null,connector_state text not null,last_checked_at timestamptz,last_success_at timestamptz,
 detected_integration_method text,last_http_status integer,last_content_type text,last_probe_bytes integer,
 last_error text,consecutive_failures integer not null default 0,adapter_tested_at timestamptz,
 last_import_at timestamptz,last_import_count integer not null default 0,next_check_at timestamptz,
 updated_at timestamptz not null default now(),adapter_config jsonb not null default '{}',
 refresh_interval_minutes integer not null default 1440
);
create table public.sector_source_registry(
 id uuid primary key,organization_id uuid not null,source_name text not null,source_url text not null,
 last_checked_at timestamptz,last_success_at timestamptz,updated_at timestamptz not null default now()
);
create table public.velora_source_connector_runs(
 id uuid primary key default gen_random_uuid(),organization_id uuid not null,source_id uuid not null,
 run_kind text not null,integration_method text,outcome text not null,http_status integer,
 content_type text,probe_bytes integer not null default 0,error_message text,
 started_at timestamptz not null default now(),completed_at timestamptz not null default now(),
 metadata jsonb not null default '{}'
);

\ir ../migrations/20261230220000_canadabuys_atomic_finalization.sql

insert into public.velora_global_source_intake(
 id,organization_id,source_name,source_url,status,connector_state,next_check_at,refresh_interval_minutes
) values (
 '74766e20-30b4-48e5-9360-f59a970c10c3','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
 'CanadaBuys — Open Tender Notices CSV',
 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv',
 'connected','running',now()+interval '30 minutes',1440
);
insert into public.sector_source_registry(id,organization_id,source_name,source_url)
values(
 '75a7b4ff-53bd-4820-972e-5887099f6e3b','fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
 'CanadaBuys federal tender opportunities',
 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv'
);

create function public.test_canadabuys_injected_failure() returns trigger language plpgsql as $$
begin
 if current_setting('test.fail_registry',true)='on' then
   raise exception 'injected registry update failure';
 end if;
 return new;
end
$$;
create trigger test_canadabuys_registry_failure before update on public.sector_source_registry
for each row execute function public.test_canadabuys_injected_failure();

create function public.test_canadabuys_run_insert_failure() returns trigger language plpgsql as $$
begin
 if current_setting('test.fail_run',true)='on' then
   raise exception 'injected source-run ledger insert failure';
 end if;
 return new;
end
$$;
create trigger test_canadabuys_run_failure before insert on public.velora_source_connector_runs
for each row execute function public.test_canadabuys_run_insert_failure();

select set_config('request.jwt.claim.role','authenticated',false);
do $role_denial$
declare v_denied boolean:=false;
begin
 begin
  perform public.velora_finalize_canadabuys_csv_run(
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7','74766e20-30b4-48e5-9360-f59a970c10c3',
   '75a7b4ff-53bd-4820-972e-5887099f6e3b',(select next_check_at from public.velora_global_source_intake),
   now()-interval '1 minute',now(),200,'text/csv',1234,7,'{}','{"test":"role denial"}'
  );
 exception when insufficient_privilege then v_denied:=true; end;
 if not v_denied then raise exception 'FAIL: authenticated role executed service-role-only finalization'; end if;
end
$role_denial$;

select set_config('request.jwt.claim.role','service_role',false);
select set_config('test.fail_registry','on',false);
do $registry_failure$
declare v_failed boolean:=false;
begin
 begin
  perform public.velora_finalize_canadabuys_csv_run(
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7','74766e20-30b4-48e5-9360-f59a970c10c3',
   '75a7b4ff-53bd-4820-972e-5887099f6e3b',(select next_check_at from public.velora_global_source_intake),
   now()-interval '1 minute',now(),200,'text/csv',1234,7,'{}','{"test":"registry failure"}'
  );
 exception when others then v_failed:=sqlerrm like '%injected registry update failure%'; end;
 if not v_failed then raise exception 'FAIL: registry failure was not propagated'; end if;
 if (select connector_state from public.velora_global_source_intake) <> 'running'
    or (select count(*) from public.velora_source_connector_runs) <> 0
    or (select last_success_at from public.sector_source_registry) is not null then
   raise exception 'FAIL: registry failure left a partial successful finalization';
 end if;
end
$registry_failure$;

select set_config('test.fail_registry','off',false);
select set_config('test.fail_run','on',false);
do $ledger_failure$
declare v_failed boolean:=false;
begin
 begin
  perform public.velora_finalize_canadabuys_csv_run(
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7','74766e20-30b4-48e5-9360-f59a970c10c3',
   '75a7b4ff-53bd-4820-972e-5887099f6e3b',(select next_check_at from public.velora_global_source_intake),
   now()-interval '1 minute',now(),200,'text/csv',1234,7,'{}','{"test":"ledger failure"}'
  );
 exception when others then v_failed:=sqlerrm like '%injected source-run ledger insert failure%'; end;
 if not v_failed then raise exception 'FAIL: ledger failure was not propagated'; end if;
 if (select connector_state from public.velora_global_source_intake) <> 'running'
    or (select count(*) from public.velora_source_connector_runs) <> 0
    or (select last_success_at from public.sector_source_registry) is not null then
   raise exception 'FAIL: ledger failure left a partial successful finalization';
 end if;
end
$ledger_failure$;

select set_config('test.fail_run','off',false);
do $success$
declare v_result jsonb;
begin
 v_result:=public.velora_finalize_canadabuys_csv_run(
  'fe577b61-ce5a-4a47-9663-32cf9a19b2d7','74766e20-30b4-48e5-9360-f59a970c10c3',
  '75a7b4ff-53bd-4820-972e-5887099f6e3b',(select next_check_at from public.velora_global_source_intake),
  now()-interval '1 minute',now(),200,'text/csv',1234,7,
  '{"parser":"test"}','{"records_inserted":7}'
 );
 if v_result->>'outcome'<>'connected' then raise exception 'FAIL: finalization did not return connected'; end if;
 if (select connector_state from public.velora_global_source_intake)<>'connected'
    or (select last_import_count from public.velora_global_source_intake)<>7
    or (select count(*) from public.velora_source_connector_runs where outcome='connected')<>1
    or (select last_success_at from public.sector_source_registry) is null then
   raise exception 'FAIL: successful finalization did not commit all three records';
 end if;
end
$success$;

do $stale_lease$
declare v_failed boolean:=false; v_registry_before timestamptz;
begin
 select last_success_at into v_registry_before from public.sector_source_registry;
 begin
  perform public.velora_finalize_canadabuys_csv_run(
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7','74766e20-30b4-48e5-9360-f59a970c10c3',
   '75a7b4ff-53bd-4820-972e-5887099f6e3b',now()-interval '1 day',
   now()-interval '1 minute',now(),200,'text/csv',1234,8,'{}','{"test":"stale lease"}'
  );
 exception when serialization_failure then v_failed:=true; end;
 if not v_failed then raise exception 'FAIL: stale lease finalization was accepted'; end if;
 if (select count(*) from public.velora_source_connector_runs where outcome='connected')<>1
    or (select last_success_at from public.sector_source_registry) is distinct from v_registry_before
    or (select connector_state from public.velora_global_source_intake)<>'connected' then
   raise exception 'FAIL: stale lease failure did not roll back earlier writes';
 end if;
end
$stale_lease$;

select 'PASS: CanadaBuys finalization is atomic, auditable and lease-bound' as result;
