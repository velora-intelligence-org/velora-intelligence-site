-- Permit only the exact public Grants.gov API fields used by the bounded
-- current-status verifier. This does not enable a source or change its rights state.
BEGIN;

DO $migration$
DECLARE
  v_matches integer;
BEGIN
  SELECT count(*) INTO v_matches
  FROM public.sector_source_registry
  WHERE organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    AND source_name = 'Grants.gov Applicant Search API'
    AND source_url = 'https://api.grants.gov/v1/api/search2'
    AND enabled IS TRUE
    AND rights_status = 'open_data'
    AND health_status = 'healthy'
    AND access_mode = 'public_no_key';

  IF v_matches > 1 THEN
    RAISE EXCEPTION 'Expected at most one enabled, rights-approved Grants.gov source row; found %', v_matches;
  END IF;

  IF v_matches = 1 THEN
    UPDATE public.sector_source_registry AS r
    SET permitted_fields = ARRAY(
      SELECT DISTINCT field
      FROM unnest(
        coalesce(r.permitted_fields, ARRAY[]::text[])
        || ARRAY['id','number','title','oppStatus','openDate','closeDate']::text[]
      ) AS permitted(field)
      ORDER BY field
    ),
    terms_url = 'https://www.grants.gov/api/terms-conditions',
    notes = concat_ws(E'\\n\\n', nullif(r.notes,''), 'Current-status verification uses the official public Search2 and fetchOpportunity APIs. Exact API fields: id, number, title, oppStatus, openDate and closeDate. Only exact record identity plus conclusive publisher status may be persisted. Attribution: This product uses the Grants.gov API but is not endorsed or certified by the U.S. Department of Health and Human Services. See https://www.grants.gov/api/api-guide and https://www.grants.gov/api/terms-conditions.'),
    updated_at = now()
    WHERE r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
      AND r.source_name = 'Grants.gov Applicant Search API'
      AND r.source_url = 'https://api.grants.gov/v1/api/search2'
      AND r.enabled IS TRUE
      AND r.rights_status = 'open_data'
      AND r.health_status = 'healthy'
      AND r.access_mode = 'public_no_key';
  END IF;
END;
$migration$;

COMMIT;
