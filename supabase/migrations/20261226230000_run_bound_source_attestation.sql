-- Run-bound, HMAC-authenticated source evidence.
-- This replaces the earlier digest-only trust boundary for TED and World Bank runs.
begin;

alter table public.sector_source_verification_evidence
  add column if not exists source_run_id uuid references public.sector_source_runs(id) on delete restrict,
  add column if not exists importer_key text,
  add column if not exists protocol_version text,
  add column if not exists attestation_key_id text,
  add column if not exists attestation_signature text,
  add column if not exists attestation_nonce text,
  add column if not exists fetched_at timestamptz,
  add column if not exists completed_at timestamptz,
  add column if not exists http_status integer,
  add column if not exists fetched_count integer,
  add column if not exists parsed_count integer,
  add column if not exists candidate_count integer,
  add column if not exists inserted_count integer,
  add column if not exists duplicate_count integer,
  add column if not exists rejected_count integer,
  add column if not exists error_count integer;

do $constraints$
begin
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_verification_evidence'::regclass and conname='sector_source_evidence_protocol_check') then
    alter table public.sector_source_verification_evidence add constraint sector_source_evidence_protocol_check
      check (protocol_version is null or protocol_version = '1');
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_verification_evidence'::regclass and conname='sector_source_evidence_signature_check') then
    alter table public.sector_source_verification_evidence add constraint sector_source_evidence_signature_check
      check (attestation_signature is null or attestation_signature ~ '^[0-9a-f]{64}$');
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_verification_evidence'::regclass and conname='sector_source_evidence_nonce_check') then
    alter table public.sector_source_verification_evidence add constraint sector_source_evidence_nonce_check
      check (attestation_nonce is null or attestation_nonce ~ '^[A-Za-z0-9_-]{22,128}$');
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_verification_evidence'::regclass and conname='sector_source_evidence_http_check') then
    alter table public.sector_source_verification_evidence add constraint sector_source_evidence_http_check
      check (http_status is null or http_status between 100 and 599);
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_verification_evidence'::regclass and conname='sector_source_evidence_counts_check') then
    alter table public.sector_source_verification_evidence add constraint sector_source_evidence_counts_check
      check (
        pg_catalog.num_nonnulls(fetched_count,parsed_count,candidate_count,inserted_count,duplicate_count,rejected_count,error_count) = 0
        or (
          pg_catalog.num_nonnulls(fetched_count,parsed_count,candidate_count,inserted_count,duplicate_count,rejected_count,error_count) = 7
          and fetched_count >= 0 and parsed_count >= 0 and candidate_count >= 0
          and inserted_count >= 0 and duplicate_count >= 0 and rejected_count >= 0 and error_count >= 0
          and parsed_count <= fetched_count
          and candidate_count + rejected_count = parsed_count
          and inserted_count + duplicate_count = candidate_count
        )
      );
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_verification_evidence'::regclass and conname='sector_source_evidence_attestation_bundle_check') then
    alter table public.sector_source_verification_evidence add constraint sector_source_evidence_attestation_bundle_check
      check (
        (source_run_id is null and importer_key is null and protocol_version is null
         and attestation_key_id is null and attestation_signature is null and attestation_nonce is null
         and fetched_at is null and completed_at is null and http_status is null
         and fetched_count is null and parsed_count is null and candidate_count is null
         and inserted_count is null and duplicate_count is null and rejected_count is null and error_count is null)
        or
        (source_run_id is not null and importer_key is not null and protocol_version = '1'
         and attestation_key_id is not null and attestation_signature is not null and attestation_nonce is not null
         and fetched_at is not null and completed_at is not null and http_status is not null
         and fetched_count is not null and parsed_count is not null and candidate_count is not null
         and inserted_count is not null and duplicate_count is not null and rejected_count is not null and error_count is not null)
      );
  end if;
end
$constraints$;

create unique index if not exists sector_source_evidence_one_attestation_per_run
  on public.sector_source_verification_evidence(source_run_id)
  where source_run_id is not null;
create unique index if not exists sector_source_evidence_nonce_unique
  on public.sector_source_verification_evidence(organization_id, attestation_nonce)
  where attestation_nonce is not null;

create or replace function public.prevent_source_run_evidence_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  raise exception 'source-run attestation evidence is append-only'
    using errcode = '55000';
end;
$function$;
revoke all on function public.prevent_source_run_evidence_mutation() from public, anon, authenticated, service_role;
drop trigger if exists sector_source_run_evidence_append_only on public.sector_source_verification_evidence;
create trigger sector_source_run_evidence_append_only
before update or delete on public.sector_source_verification_evidence
for each row execute function public.prevent_source_run_evidence_mutation();

create or replace function public.record_source_run_attestation(
  p_fields text[],
  p_signature_hex text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_run public.sector_source_runs%rowtype;
  v_registry public.sector_source_registry%rowtype;
  v_evidence_id uuid;
  v_org_id uuid;
  v_registry_id uuid;
  v_run_id uuid;
  v_importer text;
  v_source_name text;
  v_endpoint text;
  v_adapter text;
  v_fetched_at timestamptz;
  v_completed_at timestamptz;
  v_http_status integer;
  v_fetched_count integer;
  v_parsed_count integer;
  v_candidate_count integer;
  v_inserted_count integer;
  v_duplicate_count integer;
  v_rejected_count integer;
  v_error_count integer;
begin
  if pg_catalog.current_setting('request.jwt.claim.role', true) is distinct from 'service_role' then
    raise exception 'source-run attestation writer requires service_role'
      using errcode = '42501';
  end if;

  if p_fields is null or pg_catalog.array_ndims(p_fields) is distinct from 1
     or pg_catalog.array_lower(p_fields,1) is distinct from 1
     or pg_catalog.cardinality(p_fields) <> 21
     or exists (select 1 from pg_catalog.unnest(p_fields) as f(value) where value is null)
     or p_signature_hex is null or p_signature_hex !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid V1 source-run attestation structure'
      using errcode = '22023';
  end if;

  if p_fields[1] <> '1' or p_fields[2] !~ '^[A-Za-z0-9._-]{1,96}$'
     or p_fields[3] !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
     or p_fields[4] !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
     or p_fields[5] !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
     or p_fields[8] !~ '^https://'
     or p_fields[10] !~ '^[0-9a-f]{64}$'
     or p_fields[11] !~ '^[0-9]{13}$' or p_fields[12] !~ '^[0-9]{13}$'
     or p_fields[13] !~ '^[0-9]{3}$'
     or p_fields[14] !~ '^[0-9]+$' or p_fields[15] !~ '^[0-9]+$'
     or p_fields[16] !~ '^[0-9]+$' or p_fields[17] !~ '^[0-9]+$'
     or p_fields[18] !~ '^[0-9]+$' or p_fields[19] !~ '^[0-9]+$'
     or p_fields[20] !~ '^[0-9]+$'
     or p_fields[21] !~ '^[A-Za-z0-9_-]{22,128}$' then
    raise exception 'invalid V1 source-run attestation field format'
      using errcode = '22023';
  end if;

  if not velora_private.verify_source_run_attestation(p_fields[2], p_fields, p_signature_hex) then
    raise exception 'source-run attestation signature is invalid or its key is not active'
      using errcode = '42501';
  end if;

  v_org_id := p_fields[3]::uuid;
  v_registry_id := p_fields[4]::uuid;
  v_run_id := p_fields[5]::uuid;
  v_importer := p_fields[6];
  v_source_name := p_fields[7];
  v_endpoint := p_fields[8];
  v_adapter := p_fields[9];
  v_fetched_at := pg_catalog.to_timestamp(p_fields[11]::numeric / 1000);
  v_completed_at := pg_catalog.to_timestamp(p_fields[12]::numeric / 1000);
  v_http_status := p_fields[13]::integer;
  v_fetched_count := p_fields[14]::integer;
  v_parsed_count := p_fields[15]::integer;
  v_candidate_count := p_fields[16]::integer;
  v_inserted_count := p_fields[17]::integer;
  v_duplicate_count := p_fields[18]::integer;
  v_rejected_count := p_fields[19]::integer;
  v_error_count := p_fields[20]::integer;

  if v_importer = 'ted' then
    if v_source_name <> 'TED Europe public procurement Search API'
       or v_endpoint <> 'https://api.ted.europa.eu/v3/notices/search'
       or v_adapter <> 'ted-notices-v1' then
      raise exception 'TED attestation identity is not allowlisted' using errcode = '42501';
    end if;
  elsif v_importer = 'worldbank' then
    if v_source_name <> 'World Bank Group Procurement Notice dataset'
       or v_endpoint <> 'https://search.worldbank.org/api/v2/procnotices'
       or v_adapter <> 'worldbank-procnotices-v1' then
      raise exception 'World Bank attestation identity is not allowlisted' using errcode = '42501';
    end if;
  else
    raise exception 'importer is not allowlisted for source-run attestation' using errcode = '42501';
  end if;

  if v_http_status < 200 or v_http_status >= 300
     or v_error_count <> 0
     or v_parsed_count > v_fetched_count
     or v_candidate_count + v_rejected_count <> v_parsed_count
     or v_inserted_count + v_duplicate_count <> v_candidate_count
     or v_completed_at < v_fetched_at
     or v_completed_at > pg_catalog.clock_timestamp() + interval '5 minutes'
     or v_completed_at < pg_catalog.clock_timestamp() - interval '24 hours' then
    raise exception 'source-run attestation outcome, count or time bounds are invalid'
      using errcode = '22023';
  end if;

  select r.* into v_run
    from public.sector_source_runs as r
   where r.id = v_run_id
   for update;
  if not found then
    raise exception 'attested source run does not exist' using errcode = 'P0002';
  end if;

  if v_run.organization_id <> v_org_id
     or v_run.source_registry_id is distinct from v_registry_id
     or v_run.importer_key <> v_importer
     or v_run.source_name <> v_source_name
     or v_run.status <> 'running'
     or v_run.started_at is null
     or v_fetched_at < v_run.started_at - interval '5 minutes'
     or v_completed_at < v_run.started_at then
    raise exception 'attestation does not match a running source-run identity and start time'
      using errcode = '55000';
  end if;

  select s.* into v_registry
    from public.sector_source_registry as s
   where s.id = v_registry_id
     and s.organization_id = v_org_id
     and s.source_name = v_source_name
     and s.source_url = v_endpoint
     and s.adapter_version = v_adapter
     and s.enabled is true
     and s.rights_status = 'open_data'
   for share;
  if not found then
    raise exception 'attestation does not match an enabled, rights-approved registry identity'
      using errcode = '42501';
  end if;

  insert into public.sector_source_verification_evidence (
    organization_id, source_registry_id, source_run_id, importer_key, protocol_version,
    attestation_key_id, attestation_signature, attestation_nonce,
    official_endpoint, adapter_version, verification_status, verified_at,
    fetched_at, completed_at, http_status, fetched_count, parsed_count,
    candidate_count, inserted_count, duplicate_count, rejected_count, error_count,
    evidence_digest
  ) values (
    v_org_id, v_registry_id, v_run_id, v_importer, '1',
    p_fields[2], p_signature_hex, p_fields[21],
    v_endpoint, v_adapter, 'success', v_completed_at,
    v_fetched_at, v_completed_at, v_http_status, v_fetched_count, v_parsed_count,
    v_candidate_count, v_inserted_count, v_duplicate_count, v_rejected_count, v_error_count,
    p_fields[10]
  )
  returning id into v_evidence_id;

  return v_evidence_id;
exception
  when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow then
    raise exception 'source-run attestation contains an invalid typed field'
      using errcode = '22023';
end;
$function$;

revoke all on function public.record_source_run_attestation(text[],text)
  from public, anon, authenticated, service_role;
grant execute on function public.record_source_run_attestation(text[],text)
  to service_role;

revoke all on function public.prevent_source_run_evidence_mutation() from public, anon, authenticated, service_role;

create or replace function public.require_attested_source_run_success()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_evidence public.sector_source_verification_evidence%rowtype;
  v_requires_attestation boolean := false;
begin
  if tg_op = 'UPDATE' and old.status = 'succeeded' then
    if new is distinct from old then
      raise exception 'successful source runs are immutable'
        using errcode = '55000';
    end if;
    return new;
  end if;

  -- HMAC attestation is mandatory for the two importers whose finalizers
  -- are protected by this protocol. Other importers retain their existing
  -- success path until they are migrated to an equivalent attested finalizer.
  -- Check both identities on UPDATE so a TED/World Bank run cannot evade the
  -- gate by changing importer_key in the same statement that marks it success.
  if tg_op = 'INSERT' then
    v_requires_attestation := new.importer_key in ('ted','worldbank');
  elsif tg_op = 'UPDATE' then
    v_requires_attestation :=
      old.importer_key in ('ted','worldbank')
      or new.importer_key in ('ted','worldbank');
  end if;

  if new.status = 'succeeded' and v_requires_attestation then
    if new.source_registry_id is null or new.error_count <> 0 then
      raise exception 'successful source run requires a registry identity and zero errors'
        using errcode = '23514';
    end if;

    select e.* into v_evidence
      from public.sector_source_verification_evidence as e
     where e.source_run_id = new.id
       and e.organization_id = new.organization_id
       and e.source_registry_id = new.source_registry_id
       and e.importer_key = new.importer_key
       and e.verification_status = 'success'
       and e.protocol_version = '1'
       and e.attestation_key_id is not null
       and e.attestation_signature is not null
       and e.attestation_nonce is not null
       and e.http_status between 200 and 299
       and e.error_count = 0
       and e.fetched_count = new.fetched_count
       and e.candidate_count = new.candidate_count
       and e.inserted_count = new.inserted_count
       and e.duplicate_count = new.duplicate_count
       and e.rejected_count = new.rejected_count
       and e.evidence_digest ~ '^[0-9a-f]{64}$'
       and e.completed_at <= pg_catalog.clock_timestamp()
       and e.completed_at >= pg_catalog.clock_timestamp() - interval '24 hours';

    if not found then
      raise exception 'source run cannot succeed without matching signed run-bound evidence and counts'
        using errcode = '23514';
    end if;
  end if;
  return new;
end;
$function$;

revoke all on function public.require_attested_source_run_success() from public, anon, authenticated, service_role;
drop trigger if exists sector_source_run_attestation_success_guard on public.sector_source_runs;
create trigger sector_source_run_attestation_success_guard
before insert or update on public.sector_source_runs
for each row execute function public.require_attested_source_run_success();

comment on function public.record_source_run_attestation(text[],text) is
  'Service-role-only writer that verifies a V1 HMAC manifest and appends immutable evidence bound to the exact running source, registry row, importer and outcome.';
comment on function public.require_attested_source_run_success() is
  'Requires fresh HMAC-attested evidence for TED and World Bank success transitions; preserves the legacy success path for other importer keys and makes every succeeded run immutable.';

commit;
