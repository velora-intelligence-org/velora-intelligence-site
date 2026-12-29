-- Authorize only the public CanadaBuys fields/actions used by the single-fetch CSV adapter.
-- The official Open Government Licence permits commercial reuse subject to attribution and exclusions.
BEGIN;

DO $preflight$
DECLARE
  v_intake public.velora_global_source_intake%ROWTYPE;
  v_registry public.sector_source_registry%ROWTYPE;
  v_intake_count integer;
  v_registry_count integer;
BEGIN
  SELECT count(*) INTO v_intake_count
  FROM public.velora_global_source_intake
  WHERE organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    AND source_name = 'CanadaBuys — Open Tender Notices CSV'
    AND source_url = 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv';
  IF v_intake_count <> 1 THEN
    RAISE EXCEPTION 'Expected exactly one CanadaBuys source-intake row; no permissions were changed.';
  END IF;

  SELECT * INTO STRICT v_intake
  FROM public.velora_global_source_intake
  WHERE organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    AND source_name = 'CanadaBuys — Open Tender Notices CSV'
    AND source_url = 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv'
  FOR UPDATE;

  IF NOT FOUND
     OR v_intake.source_url <> 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv'
     OR v_intake.source_kind <> 'dataset'
     OR v_intake.access_mode <> 'public_feed'
     OR v_intake.auth_required IS NOT FALSE
     OR v_intake.rights_status <> 'permitted'
     OR v_intake.automation_allowed IS NOT TRUE
     OR v_intake.status <> 'connected'
     OR NOT (coalesce(v_intake.permitted_actions, ARRAY[]::text[]) @> ARRAY['discover','ingest','read_public_records']::text[]) THEN
    RAISE EXCEPTION 'CanadaBuys source-intake rights precondition failed; no permissions were changed.';
  END IF;

  SELECT count(*) INTO v_registry_count
  FROM public.sector_source_registry
  WHERE organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    AND source_name = 'CanadaBuys federal tender opportunities'
    AND source_url = 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv';
  IF v_registry_count <> 1 THEN
    RAISE EXCEPTION 'Expected exactly one CanadaBuys field-scope registry row; no permissions were changed.';
  END IF;

  SELECT * INTO STRICT v_registry
  FROM public.sector_source_registry
  WHERE organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    AND source_name = 'CanadaBuys federal tender opportunities'
    AND source_url = 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv'
  FOR UPDATE;

  IF NOT FOUND
     OR v_registry.enabled IS NOT TRUE
     OR v_registry.rights_status <> 'open_data'
     OR v_registry.access_mode <> 'public_no_key'
     OR v_registry.source_url NOT ILIKE 'https://canadabuys.canada.ca/%'
     OR v_registry.terms_url NOT ILIKE '%6abd20d4-7a1c-4b38-baa2-9525d0bb2fd2%' THEN
    RAISE EXCEPTION 'CanadaBuys field-scope registry precondition failed; no permissions were changed.';
  END IF;
END
$preflight$;

UPDATE public.velora_global_source_intake
SET permitted_actions = ARRAY(
      SELECT DISTINCT action
      FROM unnest(coalesce(permitted_actions, ARRAY[]::text[]) || ARRAY['verify_current_status']::text[]) AS action
      ORDER BY action
    ),
    refresh_interval_minutes = 1440,
    updated_at = now(),
    review_notes = 'Official CanadaBuys Open Tender Notices CSV is published under the Open Government Licence – Canada (https://open.canada.ca/en/open-government-licence-canada/). The licence permits commercial reuse subject to attribution and excludes personal information and third-party rights. This adapter uses public notice reference/solicitation numbers, title, buyer, publication/closing dates, tender status, procurement category and official notice URL only; free-text descriptions and personal contact details are not ingested. One daily fetch performs both import and current-status reconciliation. Attribution: Contains information licensed under the Open Government Licence – Canada. Supplier eligibility and bid-submission permission are not verified.'
WHERE organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
  AND source_name = 'CanadaBuys — Open Tender Notices CSV'
  AND source_url = 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv';

UPDATE public.sector_source_registry
SET permitted_fields = ARRAY(
      SELECT DISTINCT field
      FROM unnest(coalesce(permitted_fields, ARRAY[]::text[]) || ARRAY[
        'reference_number',
        'solicitation_number',
        'tender_status',
        'procurement_category'
      ]::text[]) AS field
      ORDER BY field
    ),
    refresh_interval_minutes = 1440,
    updated_at = now(),
    notes = coalesce(notes,'') || E'\n\nCanadaBuys CSV field scope: reference_number, solicitation_number, tender_status and procurement_category are included for official notice matching and current-status reconciliation under the Open Government Licence – Canada. Only public notice metadata is stored; free-text tender descriptions and personal contact details are excluded. One daily CSV fetch performs import and reconciliation; the separate reconciliation fetch remains disabled.'
WHERE organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
  AND source_name = 'CanadaBuys federal tender opportunities'
  AND source_url = 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv';

COMMIT;
