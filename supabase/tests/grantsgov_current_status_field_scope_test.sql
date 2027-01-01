-- Disposable PostgreSQL 17 test for the Grants.gov field-scope migration.
CREATE TABLE public.sector_source_registry (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  source_name text NOT NULL,
  source_url text NOT NULL,
  enabled boolean NOT NULL DEFAULT false,
  rights_status text NOT NULL,
  health_status text NOT NULL,
  access_mode text NOT NULL,
  permitted_fields text[] NOT NULL DEFAULT ARRAY[]::text[],
  terms_url text,
  notes text,
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.sector_source_registry
  (organization_id,source_name,source_url,enabled,rights_status,health_status,access_mode,permitted_fields,terms_url,notes)
VALUES
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','Grants.gov Applicant Search API',
   'https://api.grants.gov/v1/api/search2',true,'open_data','healthy','public_no_key',
   ARRAY['opportunity_id','title','agency','open_date','close_date'],'https://www.grants.gov/terms-and-conditions','Existing source notes.'),
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','Grants.gov Applicant Search API',
   'https://api.grants.gov/v1/api/search2?retired=true',false,'unreviewed','disabled','manual',
   ARRAY['title'],'https://www.grants.gov/terms-and-conditions','Disabled source row.' );

\ir ../migrations/20270101020000_grantsgov_current_status_field_scope.sql

DO $assert$
DECLARE
  v_fields text[];
  v_rights text;
  v_enabled boolean;
  v_terms text;
  v_notes text;
  v_disabled_fields text[];
BEGIN
  SELECT permitted_fields,rights_status,enabled,terms_url,notes
    INTO v_fields,v_rights,v_enabled,v_terms,v_notes
  FROM public.sector_source_registry
  WHERE source_url='https://api.grants.gov/v1/api/search2';

  IF NOT (v_fields @> ARRAY['opportunity_id','title','agency','open_date','close_date','id','number','oppStatus','openDate','closeDate']::text[]) THEN
    RAISE EXCEPTION 'Exact public API fields were not added or existing field scope was lost: %',v_fields;
  END IF;
  IF v_rights <> 'open_data' OR v_enabled IS NOT TRUE THEN
    RAISE EXCEPTION 'Migration changed the existing source rights or enablement state.';
  END IF;
  IF v_terms <> 'https://www.grants.gov/api/terms-conditions' OR position('Attribution:' in v_notes)=0 THEN
    RAISE EXCEPTION 'API-specific terms and attribution were not recorded.';
  END IF;

  SELECT permitted_fields INTO v_disabled_fields
  FROM public.sector_source_registry
  WHERE source_url='https://api.grants.gov/v1/api/search2?retired=true';
  IF v_disabled_fields <> ARRAY['title']::text[] THEN
    RAISE EXCEPTION 'Disabled/unreviewed source row was modified.';
  END IF;
END;
$assert$;
