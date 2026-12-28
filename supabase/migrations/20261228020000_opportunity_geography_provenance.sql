-- Preserve geography provenance without conflating issuer, project location, or applicant eligibility.
-- Additive only: no existing country values are rewritten and no eligibility is inferred.

alter table public.opportunities
  add column if not exists source_country_raw text,
  add column if not exists source_country_field text,
  add column if not exists issuer_jurisdiction_name text,
  add column if not exists issuer_jurisdiction_iso2 text,
  add column if not exists opportunity_location_name text,
  add column if not exists opportunity_location_iso2 text,
  add column if not exists opportunity_geography_scope text,
  add column if not exists eligible_countries_source_text text,
  add column if not exists eligibility_evidence_excerpt text,
  add column if not exists eligibility_checked_at timestamptz;

alter table public.sector_opportunities
  add column if not exists source_country_raw text,
  add column if not exists source_country_field text,
  add column if not exists issuer_jurisdiction_name text,
  add column if not exists issuer_jurisdiction_iso2 text,
  add column if not exists opportunity_location_name text,
  add column if not exists opportunity_location_iso2 text,
  add column if not exists opportunity_geography_scope text,
  add column if not exists eligible_countries_source_text text,
  add column if not exists eligibility_evidence_excerpt text,
  add column if not exists eligibility_checked_at timestamptz;

do $$
declare
  target_table regclass;
  constraint_name text;
begin
  foreach target_table in array array['public.opportunities'::regclass, 'public.sector_opportunities'::regclass]
  loop
    constraint_name := case when target_table = 'public.opportunities'::regclass
      then 'opportunities_issuer_jurisdiction_iso2_chk'
      else 'sector_opportunities_issuer_jurisdiction_iso2_chk' end;
    if not exists (select 1 from pg_constraint where conrelid = target_table and conname = constraint_name) then
      execute format('alter table %s add constraint %I check (issuer_jurisdiction_iso2 is null or issuer_jurisdiction_iso2 ~ ''^[A-Z]{2}$'')', target_table, constraint_name);
    end if;

    constraint_name := case when target_table = 'public.opportunities'::regclass
      then 'opportunities_opportunity_location_iso2_chk'
      else 'sector_opportunities_opportunity_location_iso2_chk' end;
    if not exists (select 1 from pg_constraint where conrelid = target_table and conname = constraint_name) then
      execute format('alter table %s add constraint %I check (opportunity_location_iso2 is null or opportunity_location_iso2 ~ ''^[A-Z]{2}$'')', target_table, constraint_name);
    end if;

    constraint_name := case when target_table = 'public.opportunities'::regclass
      then 'opportunities_issuer_jurisdiction_iso2_fkey'
      else 'sector_opportunities_issuer_jurisdiction_iso2_fkey' end;
    if not exists (select 1 from pg_constraint where conrelid = target_table and conname = constraint_name) then
      execute format('alter table %s add constraint %I foreign key (issuer_jurisdiction_iso2) references public.velora_country_catalog(country_code)', target_table, constraint_name);
    end if;

    constraint_name := case when target_table = 'public.opportunities'::regclass
      then 'opportunities_opportunity_location_iso2_fkey'
      else 'sector_opportunities_opportunity_location_iso2_fkey' end;
    if not exists (select 1 from pg_constraint where conrelid = target_table and conname = constraint_name) then
      execute format('alter table %s add constraint %I foreign key (opportunity_location_iso2) references public.velora_country_catalog(country_code)', target_table, constraint_name);
    end if;

    constraint_name := case when target_table = 'public.opportunities'::regclass
      then 'opportunities_opportunity_geography_scope_chk'
      else 'sector_opportunities_opportunity_geography_scope_chk' end;
    if not exists (select 1 from pg_constraint where conrelid = target_table and conname = constraint_name) then
      execute format('alter table %s add constraint %I check (opportunity_geography_scope is null or opportunity_geography_scope in (''unknown'', ''single_country'', ''multi_country'', ''global'', ''not_applicable'', ''ambiguous''))', target_table, constraint_name);
    end if;
  end loop;
end $$;

comment on column public.opportunities.source_country_raw is
  'Exact country-like publisher value as received; do not normalize destructively.';
comment on column public.opportunities.source_country_field is
  'Publisher field name from which source_country_raw was copied.';
comment on column public.opportunities.issuer_jurisdiction_iso2 is
  'ISO 3166-1 alpha-2 issuer/buyer jurisdiction only; never assume this is project location or applicant eligibility.';
comment on column public.opportunities.opportunity_location_iso2 is
  'ISO 3166-1 alpha-2 project/notice location only; never assume this is issuer jurisdiction or applicant eligibility.';
comment on column public.opportunities.opportunity_geography_scope is
  'Explicit geography scope: unknown, single_country, multi_country, global, not_applicable, or ambiguous.';
comment on column public.opportunities.eligible_countries_source_text is
  'Exact eligibility geography text from the original notice; keep unknown unless the notice explicitly states eligibility.';
comment on column public.opportunities.eligibility_evidence_excerpt is
  'Evidence excerpt supporting applicant-country eligibility; separate from issuer and project geography.';

comment on column public.sector_opportunities.source_country_raw is
  'Exact country-like publisher value as received; do not normalize destructively.';
comment on column public.sector_opportunities.source_country_field is
  'Publisher field name from which source_country_raw was copied.';
comment on column public.sector_opportunities.issuer_jurisdiction_iso2 is
  'ISO 3166-1 alpha-2 issuer/buyer jurisdiction only; never assume this is project location or applicant eligibility.';
comment on column public.sector_opportunities.opportunity_location_iso2 is
  'ISO 3166-1 alpha-2 project/notice location only; never assume this is issuer jurisdiction or applicant eligibility.';
comment on column public.sector_opportunities.opportunity_geography_scope is
  'Explicit geography scope: unknown, single_country, multi_country, global, not_applicable, or ambiguous.';
comment on column public.sector_opportunities.eligible_countries_source_text is
  'Exact eligibility geography text from the original notice; keep unknown unless the notice explicitly states eligibility.';
comment on column public.sector_opportunities.eligibility_evidence_excerpt is
  'Evidence excerpt supporting applicant-country eligibility; separate from issuer and project geography.';
