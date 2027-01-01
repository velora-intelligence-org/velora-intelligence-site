-- Seed an explicit, auditable country × sector coverage matrix.
-- New pairs start as not_assessed: catalogue completeness is not proof of source
-- availability, verified access rights, active listings, or a submission route.
insert into public.sector_country_coverage (
  organization_id, sector_key, country_code, coverage_status,
  discoverable_listing_types, source_count, verified_source_count,
  opportunity_count, limitations
)
select s.organization_id, s.sector_key, c.country_code, 'not_assessed',
       '{}'::text[], 0, 0, 0,
       'Seeded from active catalogues; discovery, access-rights review and verification remain required.'
from public.sector_catalog s
cross join public.velora_country_catalog c
where c.active = true
on conflict (organization_id, sector_key, country_code) do nothing;

-- Count only source-registry records whose sector and declared country scope
-- actually include the pair. Do not infer verification from health alone.
update public.sector_country_coverage coverage
set
  source_count = (
    select count(*)::integer
    from public.sector_source_registry source
    join public.sector_catalog sector
      on sector.organization_id = source.organization_id
     and sector.sector_key = coverage.sector_key
    where source.organization_id = coverage.organization_id
      and (source.sector is null
        or lower(trim(source.sector)) in (lower(coverage.sector_key), lower(sector.sector_name)))
      and (coalesce(cardinality(source.country_codes), 0) = 0
        or coverage.country_code = any(source.country_codes))
  ),
  -- Keep verified_source_count at zero until a source has explicit, auditable
  -- rights/identity verification recorded by the verification workflow.
  verified_source_count = 0,
  opportunity_count = (
    select count(*)::integer
    from public.sector_opportunities opportunity
    join public.sector_catalog sector
      on sector.organization_id = opportunity.organization_id
     and sector.sector_key = coverage.sector_key
    where opportunity.organization_id = coverage.organization_id
      and lower(trim(opportunity.sector)) in (lower(coverage.sector_key), lower(sector.sector_name))
      and opportunity.country_code = coverage.country_code
  ),
  updated_at = now();
