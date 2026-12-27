\set ON_ERROR_STOP on
begin;

-- Least-privilege migration must remove dangerous grants while retaining
-- authenticated workspace CRUD for existing RLS policies.
do $assert$
declare
  v_column record;
begin
  if has_table_privilege('anon','public.sector_source_registry','SELECT')
     or has_table_privilege('anon','public.sector_source_registry','INSERT')
     or has_table_privilege('anon','public.sector_source_registry','UPDATE')
     or has_table_privilege('anon','public.sector_source_registry','DELETE')
     or has_table_privilege('anon','public.sector_source_registry','TRUNCATE')
     or has_table_privilege('anon','public.sector_source_registry','REFERENCES')
     or has_table_privilege('anon','public.sector_source_registry','TRIGGER') then
    raise exception 'anon must have no direct table privileges';
  end if;
  if has_table_privilege('authenticated','public.sector_source_registry','TRUNCATE')
     or has_table_privilege('authenticated','public.sector_source_registry','REFERENCES')
     or has_table_privilege('authenticated','public.sector_source_registry','TRIGGER') then
    raise exception 'authenticated must not have truncate, references or trigger privileges';
  end if;
  if has_table_privilege('service_role','public.sector_source_registry','TRUNCATE')
     or has_table_privilege('service_role','public.sector_source_registry','REFERENCES')
     or has_table_privilege('service_role','public.sector_source_registry','TRIGGER') then
    raise exception 'service_role must not bypass row guards with truncate or trigger privileges';
  end if;
  for v_column in
    select column_name from information_schema.columns
    where table_schema='public' and table_name='sector_source_registry'
  loop
    if has_column_privilege('anon','public.sector_source_registry',v_column.column_name,'REFERENCES')
       or has_column_privilege('authenticated','public.sector_source_registry',v_column.column_name,'REFERENCES') then
      raise exception 'column-level REFERENCES remains for column %', v_column.column_name;
    end if;
  end loop;
  if not has_table_privilege('authenticated','public.sector_source_registry','SELECT')
     or not has_table_privilege('authenticated','public.sector_source_registry','INSERT')
     or not has_table_privilege('authenticated','public.sector_source_registry','UPDATE')
     or not has_table_privilege('authenticated','public.sector_source_registry','DELETE') then
    raise exception 'authenticated workspace CRUD privileges must remain available to RLS';
  end if;
end
$assert$;

insert into public.sector_source_registry (id, organization_id, sector, source_name, source_type, source_url)
values
('00000000-0000-0000-0000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector','Test Registry Source','api','https://api.example.gov/notices'),
('00000000-0000-0000-0000-000000000002','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector','M49 Valid Source','directory','https://directory.example.gov');

-- Three-digit strings, including leading zeroes, are accepted.
update public.sector_source_registry
set country_area_m49_codes = array['004','840']
where id='00000000-0000-0000-0000-000000000002';
do $assert$
begin
  if (select country_area_m49_codes from public.sector_source_registry where id='00000000-0000-0000-0000-000000000002') <> array['004','840']::text[] then
    raise exception 'valid three-digit M49 codes were not retained';
  end if;
end
$assert$;

-- Non-three-digit identifiers are rejected.
do $assert$
begin
  begin
    update public.sector_source_registry set country_area_m49_codes=array['US'] where id='00000000-0000-0000-0000-000000000002';
    raise exception 'expected two-character M49 value to fail';
  exception when check_violation then null;
  end;
  begin
    update public.sector_source_registry set country_area_m49_codes=array['1234'] where id='00000000-0000-0000-0000-000000000002';
    raise exception 'expected four-digit M49 value to fail';
  exception when check_violation then null;
  end;
  begin
    update public.sector_source_registry set country_area_m49_codes=array['12A'] where id='00000000-0000-0000-0000-000000000002';
    raise exception 'expected alphanumeric M49 value to fail';
  exception when check_violation then null;
  end;
end
$assert$;

-- A row cannot be inserted directly in live_verified state.
do $assert$
begin
  begin
    insert into public.sector_source_registry (organization_id,sector,source_name,source_type,source_url,source_lifecycle_state,live_verification_evidence_id,live_verified_at)
    values ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector','Forged','api','https://api.example.gov','live_verified',gen_random_uuid(),now());
    raise exception 'expected direct live_verified insert to fail';
  exception when insufficient_privilege then null;
  end;
end
$assert$;

-- Ordinary authenticated members cannot promote a source.
set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
do $assert$
begin
  begin
    update public.sector_source_registry set source_lifecycle_state='live_verified'
    where id='00000000-0000-0000-0000-000000000001';
    raise exception 'expected member lifecycle promotion to fail';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from public.sector_source_verification_evidence;
    raise exception 'expected evidence table read to be denied';
  exception when insufficient_privilege then null;
  end;
end
$assert$;
reset role;

-- Trusted service role can only promote with a successful evidence row that
-- matches workspace, source row, endpoint and adapter version.
set local role service_role;
select set_config('request.jwt.claim.role','service_role',true);
do $assert$
declare
  v_bad_id uuid;
  v_good_id uuid;
  v_verified_at timestamptz := pg_catalog.clock_timestamp() - interval '1 hour';
begin
  update public.sector_source_registry set freshness_sla_hours=24
  where id='00000000-0000-0000-0000-000000000001';

  insert into public.sector_source_verification_evidence
    (organization_id,source_registry_id,official_endpoint,adapter_version,verification_status,verified_at,evidence_digest)
  values
    ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','00000000-0000-0000-0000-000000000001',
     'https://wrong.example.gov/notices','adapter-1','success',v_verified_at,repeat('a',64))
  returning id into v_bad_id;

  begin
    update public.sector_source_registry
    set source_lifecycle_state='live_verified',adapter_version='adapter-1',live_verification_evidence_id=v_bad_id
    where id='00000000-0000-0000-0000-000000000001';
    raise exception 'expected mismatched endpoint evidence to fail';
  exception when check_violation then null;
  end;

  -- Stale successful evidence must not satisfy a 24-hour freshness SLA.
  insert into public.sector_source_verification_evidence
    (organization_id,source_registry_id,official_endpoint,adapter_version,verification_status,verified_at,evidence_digest)
  values
    ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','00000000-0000-0000-0000-000000000001',
     'https://api.example.gov/notices','adapter-1','success','2026-12-20 08:00:00+00',repeat('c',64))
  returning id into v_bad_id;

  begin
    update public.sector_source_registry
    set source_lifecycle_state='live_verified',adapter_version='adapter-1',live_verification_evidence_id=v_bad_id
    where id='00000000-0000-0000-0000-000000000001';
    raise exception 'expected stale evidence to fail';
  exception when check_violation then null;
  end;

  insert into public.sector_source_verification_evidence
    (organization_id,source_registry_id,official_endpoint,adapter_version,verification_status,verified_at,evidence_digest)
  values
    ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','00000000-0000-0000-0000-000000000001',
     'https://api.example.gov/notices','adapter-1','success',v_verified_at,repeat('b',64))
  returning id into v_good_id;

  -- Evidence is append-only even for the trusted service role.
  begin
    update public.sector_source_verification_evidence
    set verification_status='failed'
    where id=v_good_id;
    raise exception 'expected evidence update to be denied';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.sector_source_verification_evidence where id=v_good_id;
    raise exception 'expected evidence delete to be denied';
  exception when insufficient_privilege then null;
  end;

  -- Deleting a source row must not cascade-delete its append-only evidence.
  begin
    delete from public.sector_source_registry
    where id='00000000-0000-0000-0000-000000000001';
    raise exception 'expected source deletion with retained evidence to be blocked';
  exception when foreign_key_violation then null;
  end;

  update public.sector_source_registry
  set source_lifecycle_state='live_verified',adapter_version='adapter-1',live_verification_evidence_id=v_good_id
  where id='00000000-0000-0000-0000-000000000001';

  -- A live source cannot remove its required freshness SLA.
  begin
    update public.sector_source_registry
    set freshness_sla_hours=null
    where id='00000000-0000-0000-0000-000000000001';
    raise exception 'expected removal of freshness SLA to fail';
  exception when check_violation then null;
  end;

  -- Rebinding a verified source to another workspace must revalidate its evidence.
  begin
    update public.sector_source_registry
    set organization_id='15a8985d-8fd7-49bb-bf62-dc23e1b6fa59'
    where id='00000000-0000-0000-0000-000000000001';
    raise exception 'expected organization change on verified source to fail';
  exception when check_violation then null;
  end;

  if not exists (
    select 1 from public.sector_source_registry
    where id='00000000-0000-0000-0000-000000000001'
      and source_lifecycle_state='live_verified'
      and live_verification_evidence_id=v_good_id
      and live_verified_at=v_verified_at
  ) then
    raise exception 'matching server evidence did not promote source with evidence timestamp';
  end if;

end
$assert$;
reset role;

-- A workspace member cannot alter the endpoint of an already live-verified source.
set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
do $assert$
begin
  begin
    update public.sector_source_registry set source_url='https://attacker.example/changed'
    where id='00000000-0000-0000-0000-000000000001';
    raise exception 'expected member source endpoint change on live source to fail';
  exception when insufficient_privilege then null;
  end;
end
$assert$;
reset role;

-- Service role can demote a source; the current verification timestamp is cleared.
set local role service_role;
select set_config('request.jwt.claim.role','service_role',true);
update public.sector_source_registry
set source_lifecycle_state='degraded'
where id='00000000-0000-0000-0000-000000000001';
do $assert$
begin
  if (select live_verified_at from public.sector_source_registry where id='00000000-0000-0000-0000-000000000001') is not null then
    raise exception 'leaving live_verified must clear the current live verification timestamp';
  end if;
end
$assert$;
reset role;

select 'source registry metadata migration assertions passed' as result;
rollback;
