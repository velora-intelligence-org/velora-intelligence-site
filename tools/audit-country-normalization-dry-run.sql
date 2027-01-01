-- READ-ONLY dry-run audit for issue #162.
-- This script never updates opportunity records. Review every proposed mapping
-- before designing any backfill. Source jurisdiction is not applicant eligibility.
--
-- Safe candidate mapping here is deliberately narrow: an exact normalized
-- country-name match against the ISO 3166-1 alpha-2 catalogue. ISO alpha-3
-- abbreviations, regional labels, compound values, and jurisdiction notes
-- are reported separately and are NOT converted by this script.

-- 1. Inventory summary.
with inventory as (
  select s.id, s.country, s.country_code, c.country_code as exact_catalog_name_candidate
  from public.sector_opportunities s
  left join public.velora_country_catalog c
    on lower(btrim(c.country_name)) = lower(btrim(s.country))
   and c.active = true
)
select
  count(*) as total_records,
  count(*) filter (where country is null or btrim(country) = '') as missing_country,
  count(*) filter (where country_code ~ '^[A-Z]{2}$') as existing_alpha2_country_code,
  count(*) filter (where country_code is null and country ~ '^[A-Z]{3}$') as alpha3_label_without_alpha2_code,
  count(*) filter (where country_code is null and exact_catalog_name_candidate is not null) as exact_catalog_name_candidates,
  count(*) filter (
    where country_code is null and country is not null and (
      country ilike '%region%' or country ilike '%africa%' or country ilike '%world%'
      or country ilike '%only%' or country ilike '%jurisdiction%'
      or country like '%,%' or country like '%—%'
    )
  ) as regional_compound_or_qualified_labels
from inventory;

-- 2. Exact country-name mappings for human review. Ambiguous candidates surface
-- as multiple codes and must not be auto-applied.
select s.country as source_country_raw,
  array_agg(distinct c.country_code order by c.country_code) as candidate_alpha2_codes,
  count(*) as affected_records,
  array_agg(distinct s.source_name order by s.source_name)
    filter (where s.source_name is not null) as observed_sources
from public.sector_opportunities s
join public.velora_country_catalog c
  on lower(btrim(c.country_name)) = lower(btrim(s.country)) and c.active = true
where s.country_code is null and s.country is not null and btrim(s.country) <> ''
group by s.country
order by affected_records desc, s.country;

-- 3. ISO alpha-3-looking labels. No conversion is attempted without an explicit,
-- versioned ISO alpha-3 to alpha-2 mapping table.
select s.country as source_country_raw, count(*) as affected_records,
  array_agg(distinct s.source_name order by s.source_name)
    filter (where s.source_name is not null) as observed_sources
from public.sector_opportunities s
where s.country_code is null and s.country ~ '^[A-Z]{3}$'
group by s.country
order by affected_records desc, s.country;

-- 4. Regional, compound, and qualified labels. These remain unmapped until
-- source meaning and geographic scope are independently resolved.
select s.country as source_country_raw, count(*) as affected_records,
  array_agg(distinct s.source_name order by s.source_name)
    filter (where s.source_name is not null) as observed_sources
from public.sector_opportunities s
where s.country_code is null and s.country is not null and btrim(s.country) <> ''
  and (s.country ilike '%region%' or s.country ilike '%africa%'
    or s.country ilike '%world%' or s.country ilike '%only%'
    or s.country ilike '%jurisdiction%' or s.country like '%,%'
    or s.country like '%—%')
group by s.country
order by affected_records desc, s.country;

-- 5. Remaining unresolved values after exact-name candidates and alpha-3
-- labels are excluded. This is a review queue, not a mapping proposal.
select s.country as source_country_raw, count(*) as affected_records,
  array_agg(distinct s.source_name order by s.source_name)
    filter (where s.source_name is not null) as observed_sources
from public.sector_opportunities s
where s.country_code is null and s.country is not null and btrim(s.country) <> ''
  and s.country !~ '^[A-Z]{3}$'
  and not exists (
    select 1 from public.velora_country_catalog c
    where c.active = true and lower(btrim(c.country_name)) = lower(btrim(s.country))
  )
  and not (s.country ilike '%region%' or s.country ilike '%africa%'
    or s.country ilike '%world%' or s.country ilike '%only%'
    or s.country ilike '%jurisdiction%' or s.country like '%,%'
    or s.country like '%—%')
group by s.country
order by affected_records desc, s.country;
