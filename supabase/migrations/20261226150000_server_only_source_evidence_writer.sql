
-- Normalize the existing World Bank endpoint before installing the trusted-identity guard.
-- The guard intentionally rejects runtime changes to this identity and adapter version.
update public.sector_source_registry
set source_url = 'https://search.worldbank.org/api/v2/procnotices',
    adapter_version = 'worldbank-procnotices-v1',
    official_documentation_url = 'https://projects.worldbank.org/en/projects-operations/procurement?srce=both'
where organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
  and source_name = 'World Bank Group Procurement Notice dataset'
  and source_url = 'https://projects.worldbank.org/en/projects-operations/procurement?srce=both';

-- Protect the allowlisted publisher identity at the table boundary. The earlier
-- checks in the RPC are not a substitute for guarding registry INSERT/UPDATE.
create or replace function public.guard_trusted_publisher_registry_identity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $guard$
declare
  v_role text := pg_catalog.current_setting('request.jwt.claim.role', true);
  v_is_trusted boolean;
begin
  -- Fail closed for API sessions with a missing or unexpected JWT role claim.
  -- PostgREST uses the authenticator database session; only direct administrative
  -- SQL sessions may legitimately have no request role claim.
  if v_role is null then
    if session_user in ('postgres', 'supabase_admin') then
      return new;
    end if;
    raise exception 'trusted publisher registry guard requires an authenticated database role'
      using errcode = '42501';
  end if;

  if v_role not in ('anon', 'authenticated', 'service_role') then
    raise exception 'unrecognized database API role for trusted publisher registry guard'
      using errcode = '42501';
  end if;

  if tg_op = 'DELETE' then
    if old.source_name in (
      'TED Europe public procurement Search API',
      'World Bank Group Procurement Notice dataset'
    ) or old.source_url in (
      'https://api.ted.europa.eu/v3/notices/search',
      'https://search.worldbank.org/api/v2/procnotices'
    ) then
      raise exception 'trusted publisher registry identities cannot be deleted through an API session'
        using errcode = '42501';
    end if;
    return old;
  end if;

  if tg_op = 'INSERT' then
    if new.source_name in (
      'TED Europe public procurement Search API',
      'World Bank Group Procurement Notice dataset'
    ) or new.source_url in (
      'https://api.ted.europa.eu/v3/notices/search',
      'https://search.worldbank.org/api/v2/procnotices'
    ) then
      raise exception 'trusted publisher registry identities are server-managed'
        using errcode = '42501';
    end if;
    return new;
  end if;

  v_is_trusted :=
    old.source_name in (
      'TED Europe public procurement Search API',
      'World Bank Group Procurement Notice dataset'
    )
    or new.source_name in (
      'TED Europe public procurement Search API',
      'World Bank Group Procurement Notice dataset'
    )
    or old.source_url in (
      'https://api.ted.europa.eu/v3/notices/search',
      'https://search.worldbank.org/api/v2/procnotices'
    )
    or new.source_url in (
      'https://api.ted.europa.eu/v3/notices/search',
      'https://search.worldbank.org/api/v2/procnotices'
    );

  if v_is_trusted and (
    new.organization_id is distinct from old.organization_id
    or new.source_name is distinct from old.source_name
    or new.source_url is distinct from old.source_url
    or new.enabled is distinct from old.enabled
    or new.rights_status is distinct from old.rights_status
    or new.adapter_version is distinct from old.adapter_version
    or new.freshness_sla_hours is distinct from old.freshness_sla_hours
  ) then
    raise exception 'trusted publisher identity and rights controls are server-managed'
      using errcode = '42501';
  end if;

  return new;
end;
$guard$;

revoke all on function public.guard_trusted_publisher_registry_identity() from public, anon, authenticated, service_role;

drop trigger if exists sector_source_registry_trusted_publisher_guard
  on public.sector_source_registry;
create trigger sector_source_registry_trusted_publisher_guard
before insert or update or delete on public.sector_source_registry
for each row execute function public.guard_trusted_publisher_registry_identity();

-- The registry URL for this importer must identify the actual API request endpoint,
-- not the human-facing procurement landing page. Preserve the latter as documentation.
update public.sector_source_registry
set source_url = 'https://search.worldbank.org/api/v2/procnotices',
    adapter_version = 'worldbank-procnotices-v1',
    official_documentation_url = 'https://projects.worldbank.org/en/projects-operations/procurement?srce=both'
where organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
  and source_name = 'World Bank Group Procurement Notice dataset'
  and source_url = 'https://projects.worldbank.org/en/projects-operations/procurement?srce=both';

-- Narrow, server-only evidence writer for the two approved scheduled publisher importers.
-- It records an immutable digest of the response captured by the importer. It does not
-- set source lifecycle state, source health, opportunity provenance or bidder eligibility.

create or replace function public.record_source_verification_evidence(
  p_source_name text,
  p_official_endpoint text,
  p_adapter_version text,
  p_evidence_digest text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text;
  v_source_id uuid;
  v_evidence_id uuid;
  v_org_id constant uuid := 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid;
begin
  v_role := pg_catalog.current_setting('request.jwt.claim.role', true);

  if v_role is distinct from 'service_role' then
    raise exception 'source evidence writer requires service_role'
      using errcode = '42501';
  end if;

  if p_evidence_digest is null or p_evidence_digest !~ '^[0-9a-f]{64}$' then
    raise exception 'evidence digest must be a lowercase SHA-256 hex string'
      using errcode = '22023';
  end if;

  if not (
    (p_source_name = 'TED Europe public procurement Search API'
      and p_official_endpoint = 'https://api.ted.europa.eu/v3/notices/search'
      and p_adapter_version = 'ted-notices-v1')
    or
    (p_source_name = 'World Bank Group Procurement Notice dataset'
      and p_official_endpoint = 'https://search.worldbank.org/api/v2/procnotices'
      and p_adapter_version = 'worldbank-procnotices-v1')
  ) then
    raise exception 'source, endpoint and adapter version are not on the approved evidence-writer allowlist'
      using errcode = '42501';
  end if;

  select r.id into v_source_id
  from public.sector_source_registry as r
  where r.organization_id = v_org_id
    and r.source_name = p_source_name
    and r.source_url = p_official_endpoint
    and r.adapter_version = p_adapter_version
    and r.enabled is true
    and r.rights_status = 'open_data'
  for share;

  if v_source_id is null then
    raise exception 'approved enabled source registry row was not found'
      using errcode = '42501';
  end if;

  insert into public.sector_source_verification_evidence (
    organization_id, source_registry_id, official_endpoint, adapter_version,
    verification_status, verified_at, evidence_digest
  ) values (
    v_org_id, v_source_id, p_official_endpoint, p_adapter_version,
    'success', pg_catalog.clock_timestamp(), p_evidence_digest
  )
  returning id into v_evidence_id;

  return v_evidence_id;
end;
$function$;

revoke all on function public.record_source_verification_evidence(text, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.record_source_verification_evidence(text, text, text, text)
  to service_role;

-- Prevent arbitrary service-role callers from bypassing the allowlisted writer.
-- The SECURITY DEFINER function owner performs the INSERT; trusted callers receive
-- SELECT only for operational inspection and cannot fabricate evidence rows directly.
revoke insert on table public.sector_source_verification_evidence from service_role;
grant select on table public.sector_source_verification_evidence to service_role;

comment on function public.record_source_verification_evidence(text, text, text, text) is
  'Service-role-only allowlisted writer for successful TED and World Bank scheduled publisher responses. Appends a SHA-256 evidence digest; does not promote source lifecycle state or assert opportunity eligibility.';
