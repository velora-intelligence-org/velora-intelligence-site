\set ON_ERROR_STOP on
begin;

set role service_role;
set request.jwt.claim.role = 'service_role';

do $insert_success_guard$
begin
  begin
    insert into public.sector_source_runs(
      id, organization_id, source_registry_id, source_name, importer_key,
      status, started_at, error_count
    ) values (
      '523e4567-e89b-42d3-a456-426614174000',
      'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
      '123e4567-e89b-42d3-a456-426614174000',
      'TED Europe public procurement Search API', 'ted',
      'succeeded', pg_catalog.clock_timestamp(), 0
    );
    raise exception 'service_role inserted a succeeded source run without attestation';
  exception when check_violation then
    null;
  end;

  insert into public.sector_source_runs(
    id, organization_id, source_registry_id, source_name, importer_key,
    status, started_at, error_count
  ) values (
    '623e4567-e89b-42d3-a456-426614174000',
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
    '123e4567-e89b-42d3-a456-426614174000',
    'TED Europe public procurement Search API', 'ted',
    'running', pg_catalog.clock_timestamp(), 0
  );

  if not exists (
    select 1 from public.sector_source_runs
     where id = '623e4567-e89b-42d3-a456-426614174000'
       and status = 'running'
  ) then
    raise exception 'service_role could not create a running source run';
  end if;
end
$insert_success_guard$;

reset role;
rollback;
