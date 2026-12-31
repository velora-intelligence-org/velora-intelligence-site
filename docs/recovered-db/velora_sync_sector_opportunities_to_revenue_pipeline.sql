-- ARCHIVAL SOURCE RECOVERY ONLY — NOT A MIGRATION.
-- Recovered read-only from production pg_proc on 2026-12-31.
-- Function: public.velora_sync_sector_opportunities_to_revenue_pipeline()
-- Production definition MD5: 105935d5b86a61934164c3c579f20871
-- Production owner: postgres
-- SECURITY DEFINER: true
-- proconfig: search_path=""
-- Explicit production EXECUTE ACL: postgres, service_role
--
-- Do not apply this file to production. It is stored under docs/recovered-db/
-- deliberately, not supabase/migrations/. Before any future deployment:
-- 1. establish migration provenance and schema compatibility;
-- 2. resolve the hard-coded organization/tenant scope with an approved design;
-- 3. preserve the existing owner, empty search_path, and least-privilege ACL;
-- 4. independently review SECURITY DEFINER behaviour;
-- 5. benchmark candidate indexes/query rewrites in staging.
--
-- This archive preserves the deployed definition exactly as observed. No
-- optimisation or semantic change is included.

CREATE OR REPLACE FUNCTION public.velora_sync_sector_opportunities_to_revenue_pipeline()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  inserted_count integer := 0;
begin
  with candidates as (
    select s.*
    from public.sector_opportunities s
    where s.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
      and s.status = 'new'
      and s.source_url is not null
      and s.source_url ~* '^https?://'
      and coalesce(s.opportunity_type,'') not ilike '%remote employment%'
      and coalesce(s.opportunity_type,'') not ilike '%freelance contract%'
      and coalesce(s.opportunity_type,'') not ilike '%job%'
      and not exists (
        select 1 from public.global_revenue_pipeline p
        where p.organization_id = s.organization_id
          and p.dedupe_key = 'sector-opportunity:' || s.id::text
      )
    order by s.created_at desc
    limit 100
  ), mapped as (
    select c.*,
      case
        when c.opportunity_type ilike '%grant%' or c.opportunity_type ilike '%fund%' then 'grant'
        when c.opportunity_type ilike '%supplier%' then 'supplier_deal'
        when c.opportunity_type ilike '%partner%' then 'partnership'
        when c.opportunity_type ilike '%freelance%' then 'freelance'
        when c.opportunity_type ilike '%service%' or c.opportunity_type ilike '%consult%' then 'digital_service'
        when c.opportunity_type ilike '%tender%' then 'tender'
        else 'procurement'
      end as mapped_type
    from candidates c
  ), inserted as (
    insert into public.global_revenue_pipeline (
      organization_id, created_by, opportunity_type, title, counterparty,
      country, region, source_url, evidence_url, evidence_summary,
      verification_status, stage, estimated_value, currency_code,
      deadline_at, next_action, dedupe_key, metadata
    )
    select
      m.organization_id, m.created_by, m.mapped_type, m.title,
      m.buyer_or_counterparty, m.country, m.region, m.source_url, m.source_url,
      left(coalesce(m.evidence_excerpt,m.description,''),3000),
      case when m.source_verified is true then 'in_review' else 'unverified' end,
      'discovered', coalesce(m.published_value,m.estimated_value),
      coalesce(m.published_currency::text,m.currency::text),
      m.deadline_at,
      'Verify current status, buyer/funder requirements, eligibility, submission route and commercial terms before preparing an offer.',
      'sector-opportunity:' || m.id::text,
      jsonb_build_object('sector_opportunity_id',m.id,'source_name',m.source_name,
        'opportunity_type_original',m.opportunity_type,'source_verified_flag',m.source_verified,
        'eligibility_status',m.eligibility_status,'source_evidence_captured_at',m.evidence_captured_at)
    from mapped m
    on conflict (organization_id,dedupe_key) do nothing
    returning 1
  )
  select count(*) into inserted_count from inserted;
  return jsonb_build_object('inserted',inserted_count,'batch_limit',100,'scope','non-employment sector opportunities');
end;
$function$;
