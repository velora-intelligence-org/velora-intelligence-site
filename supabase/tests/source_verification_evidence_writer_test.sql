\set ON_ERROR_STOP on
begin;

insert into public.sector_source_registry
  (organization_id,sector,source_name,source_type,source_url,enabled,health_status,rights_status,adapter_version)
values
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector',
   'TED Europe public procurement Search API','api',
   'https://api.ted.europa.eu/v3/notices/search',true,'healthy','open_data','ted-notices-v1');

do $assert$
begin
  if (select count(*) from public.sector_source_registry
      where id='ecf2548a-4018-46bd-a525-1ea52be7736d'
        and organization_id='fe577b61-ce5a-4a47-9663-32cf9a19b2d7'
        and source_name='World Bank Group Procurement Notice dataset'
        and source_url='https://search.worldbank.org/api/v2/procnotices'
        and adapter_version='worldbank-procnotices-v1'
        and official_documentation_url='https://projects.worldbank.org/en/projects-operations/procurement?srce=both'
        and enabled=false
        and rights_status='open_data'
        and health_status='degraded') <> 1 then
    raise exception 'exact World Bank registry row must be reconciled while preserving disabled state, rights status and degraded health';
  end if;

  if (select count(*) from public.sector_source_registry
      where organization_id='fe577b61-ce5a-4a47-9663-32cf9a19b2d7'
        and source_name='World Bank Group Procurement Notice dataset') <> 1 then
    raise exception 'World Bank registry reconciliation must not create or leave duplicate publisher rows';
  end if;
  if has_function_privilege('anon','public.record_source_verification_evidence(text,text,text,text)','EXECUTE') then
    raise exception 'anon must not execute evidence writer';
  end if;
  if has_function_privilege('authenticated','public.record_source_verification_evidence(text,text,text,text)','EXECUTE') then
    raise exception 'authenticated must not execute evidence writer';
  end if;
  if not has_function_privilege('service_role','public.record_source_verification_evidence(text,text,text,text)','EXECUTE') then
    raise exception 'service_role must execute evidence writer';
  end if;
  if has_table_privilege('service_role','public.sector_source_verification_evidence','INSERT') then
    raise exception 'service_role must not bypass the allowlisted writer with direct INSERT';
  end if;
  if has_table_privilege('service_role','public.sector_source_verification_evidence','UPDATE') then
    raise exception 'service_role must not rewrite appended evidence';
  end if;
  if has_table_privilege('service_role','public.sector_source_verification_evidence','DELETE') then
    raise exception 'service_role must not delete appended evidence';
  end if;
  if not has_table_privilege('service_role','public.sector_source_verification_evidence','SELECT') then
    raise exception 'service_role read access should remain available';
  end if;
end
$assert$;

set local role anon;
select set_config('request.jwt.claim.role','anon',true);
do $assert$
begin
  begin
    perform public.record_source_verification_evidence(
      'TED Europe public procurement Search API',
      'https://api.ted.europa.eu/v3/notices/search',
      'ted-notices-v1', repeat('a',64)
    );
    raise exception 'anon call unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
end
$assert$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
do $assert$
begin
  begin
    perform public.record_source_verification_evidence(
      'TED Europe public procurement Search API',
      'https://api.ted.europa.eu/v3/notices/search',
      'ted-notices-v1', repeat('a',64)
    );
    raise exception 'authenticated call unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;

  begin
    update public.sector_source_registry set rights_status='restricted'
    where source_name='TED Europe public procurement Search API';
    raise exception 'member changed trusted publisher rights status';
  exception when insufficient_privilege then null;
  end;

  -- An empty/unrecognized API role claim must fail closed, not bypass the guard.
  perform set_config('request.jwt.claim.role','',true);
  begin
    update public.sector_source_registry set rights_status='restricted'
    where source_name='TED Europe public procurement Search API';
    raise exception 'missing API role claim unexpectedly bypassed trusted publisher guard';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.role','authenticated',true);
  begin
    update public.sector_source_registry set enabled=false
    where source_name='TED Europe public procurement Search API';
    raise exception 'member disabled trusted publisher';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.sector_source_registry set adapter_version='attacker-adapter'
    where source_name='TED Europe public procurement Search API';
    raise exception 'member changed trusted publisher adapter';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.sector_source_registry set source_name='Renamed trusted publisher'
    where source_name='TED Europe public procurement Search API';
    raise exception 'member renamed trusted publisher';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.sector_source_registry set source_url='https://attacker.example/feed'
    where source_name='TED Europe public procurement Search API';
    raise exception 'member changed trusted publisher endpoint';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.sector_source_registry set organization_id='15a8985d-8fd7-49bb-bf62-dc23e1b6fa59'
    where source_name='TED Europe public procurement Search API';
    raise exception 'member moved trusted publisher to another workspace';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.sector_source_registry set freshness_sla_hours=999
    where source_name='TED Europe public procurement Search API';
    raise exception 'member changed trusted publisher freshness SLA';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.sector_source_registry
      (organization_id,sector,source_name,source_type,source_url,enabled,health_status,rights_status,adapter_version)
    values
      ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector',
       'User-created publisher alias','api','https://api.ted.europa.eu/v3/notices/search',
       true,'healthy','open_data','ted-notices-v1');
    raise exception 'member inserted row using trusted publisher endpoint';
  exception when insufficient_privilege then null;
  end;
end
$assert$;
reset role;

set local role service_role;
select set_config('request.jwt.claim.role','service_role',true);
do $assert$
declare
  v_id uuid;
begin
  -- Service role is not exempt from trusted publisher identity protection.
  begin
    insert into public.sector_source_registry
      (organization_id,sector,source_name,source_type,source_url)
    values
      ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector',
       'World Bank Group Procurement Notice dataset','api',
       'https://search.worldbank.org/api/v2/procnotices');
    raise exception 'service-role trusted publisher insert unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.sector_source_registry set enabled=false
    where source_name='TED Europe public procurement Search API';
    raise exception 'service-role trusted publisher enablement change unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.sector_source_registry set rights_status='restricted'
    where source_name='TED Europe public procurement Search API';
    raise exception 'service-role trusted publisher rights change unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.sector_source_registry set source_url='https://attacker.example/api'
    where source_name='TED Europe public procurement Search API';
    raise exception 'service-role trusted publisher endpoint change unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.sector_source_registry
    where source_name='TED Europe public procurement Search API';
    raise exception 'service-role trusted publisher deletion unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  update public.sector_source_registry set health_status='degraded'
  where source_name='TED Europe public procurement Search API';
  if not exists (
    select 1 from public.sector_source_registry
    where source_name='TED Europe public procurement Search API'
      and health_status='degraded'
      and enabled=true
      and rights_status='open_data'
      and source_url='https://api.ted.europa.eu/v3/notices/search'
  ) then
    raise exception 'service role must retain health updates without changing trusted identity';
  end if;

  begin
    perform public.record_source_verification_evidence(
      'TED Europe public procurement Search API',
      'https://api.ted.europa.eu.evil.example/v3/notices/search',
      'ted-notices-v1', repeat('a',64)
    );
    raise exception 'lookalike endpoint unexpectedly accepted';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.record_source_verification_evidence(
      'TED Europe public procurement Search API',
      'https://api.ted.europa.eu/v3/notices/search',
      'unapproved-adapter', repeat('a',64)
    );
    raise exception 'unapproved adapter unexpectedly accepted';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.record_source_verification_evidence(
      'World Bank Group Procurement Notice dataset',
      'https://projects.worldbank.org/en/projects-operations/procurement?srce=both',
      'worldbank-procnotices-v1', repeat('a',64)
    );
    raise exception 'World Bank landing page must not be recorded as the API request endpoint';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.record_source_verification_evidence(
      'Unlisted publisher',
      'https://unlisted.example/api',
      'unknown-v1', repeat('a',64)
    );
    raise exception 'unlisted publisher unexpectedly accepted';
  exception when insufficient_privilege then null;
  end;

  -- Adapter mismatch is rejected by the exact source/endpoint/adapter allowlist
  -- above. The protected registry row itself must not be mutated by service_role
  -- merely to manufacture a negative test fixture.

  -- The World Bank fixture is deliberately disabled before the guard migration.
  -- Its exact API endpoint must remain ineligible for evidence while disabled.
  begin
    perform public.record_source_verification_evidence(
      'World Bank Group Procurement Notice dataset',
      'https://search.worldbank.org/api/v2/procnotices',
      'worldbank-procnotices-v1', repeat('a',64)
    );
    raise exception 'disabled World Bank source unexpectedly accepted';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.record_source_verification_evidence(
      'TED Europe public procurement Search API',
      'https://api.ted.europa.eu/v3/notices/search',
      'ted-notices-v1', 'not-a-sha256'
    );
    raise exception 'invalid digest unexpectedly accepted';
  exception when invalid_parameter_value then null;
  end;

  v_id := public.record_source_verification_evidence(
    'TED Europe public procurement Search API',
    'https://api.ted.europa.eu/v3/notices/search',
    'ted-notices-v1', repeat('b',64)
  );

  if v_id is null or not exists (
    select 1 from public.sector_source_verification_evidence
    where id=v_id
      and organization_id='fe577b61-ce5a-4a47-9663-32cf9a19b2d7'
      and official_endpoint='https://api.ted.europa.eu/v3/notices/search'
      and adapter_version='ted-notices-v1'
      and verification_status='success'
      and evidence_digest=repeat('b',64)
  ) then
    raise exception 'writer did not append correctly bound TED evidence';
  end if;

  if (select source_lifecycle_state from public.sector_source_registry
      where source_name='TED Europe public procurement Search API')
      = 'live_verified' then
    raise exception 'evidence writer must not promote source lifecycle';
  end if;
end
$assert$;
reset role;

rollback;
