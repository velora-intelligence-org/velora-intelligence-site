-- Preserve the publisher-provided, tender-specific notice URL separately from the shared CSV provenance URL.
ALTER TABLE public.sector_opportunities
  ADD COLUMN IF NOT EXISTS canada_buys_notice_url text;

CREATE OR REPLACE FUNCTION public.velora_reconcile_canadabuys_records(
  p_rows jsonb,
  p_http_status integer,
  p_content_type text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_updated integer := 0;
  v_verified_open integer := 0;
  v_verified_not_open integer := 0;
  v_inconclusive integer := 0;
BEGIN
  IF p_http_status <> 200 THEN
    RAISE EXCEPTION 'Only HTTP 200 CanadaBuys datasets can be reconciled.';
  END IF;
  IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN
    RAISE EXCEPTION 'p_rows must be a JSON array.';
  END IF;
  IF jsonb_array_length(p_rows) > 100 THEN
    RAISE EXCEPTION 'A maximum of 100 records may be reconciled per batch.';
  END IF;

  WITH incoming AS (
    SELECT *
    FROM jsonb_to_recordset(p_rows) AS x(
      opportunity_id uuid,
      matched_reference text,
      title text,
      deadline_at timestamptz,
      is_open boolean,
      notice_url text
    )
  ),
  updated AS (
    UPDATE public.sector_opportunities AS so
    SET
      source_verified = true,
      current_status_verification = CASE
        WHEN incoming.is_open IS TRUE THEN 'verified_open'
        WHEN incoming.is_open IS FALSE THEN 'verified_not_open'
        ELSE 'unverified'
      END,
      current_status_checked_at = now(),
      deadline_at = incoming.deadline_at,
      canada_buys_notice_url = CASE
        WHEN incoming.notice_url ~* '^https://canadabuys[.]canada[.]ca(/|$)' THEN incoming.notice_url
        ELSE NULL
      END,
      match_explanation = COALESCE(so.match_explanation, '{}'::jsonb)
        || jsonb_build_object(
          'source_verification',
          jsonb_build_object(
            'checked_at', now(),
            'method', 'official_canadabuys_csv_reference_and_title_match',
            'outcome', CASE
              WHEN incoming.is_open IS TRUE THEN 'verified_open'
              WHEN incoming.is_open IS FALSE THEN 'verified_not_open'
              ELSE 'inconclusive_status_or_deadline'
            END,
            'source_host', 'canadabuys.canada.ca',
            'http_status', p_http_status,
            'content_type', p_content_type,
            'reference_match', true,
            'title_match', true,
            'notice_url_present', incoming.notice_url IS NOT NULL,
            'detail', 'Official CanadaBuys tender dataset reference and title matched. Tender-specific notice URL is stored separately from dataset provenance. Supplier eligibility and bidding permission were not verified.'
          )
        ),
      updated_at = now()
    FROM incoming
    WHERE so.id = incoming.opportunity_id
      AND so.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
      AND so.source_name = 'CanadaBuys — Open Tender Notices CSV'
      AND (
        upper(regexp_replace(COALESCE(so.source_record_id, ''), '[[:space:]]', '', 'g')) =
          upper(regexp_replace(COALESCE(incoming.matched_reference, ''), '[[:space:]]', '', 'g'))
        OR
        upper(regexp_replace(COALESCE(so.source_reference_id, ''), '[[:space:]]', '', 'g')) =
          upper(regexp_replace(COALESCE(incoming.matched_reference, ''), '[[:space:]]', '', 'g'))
      )
      AND lower(regexp_replace(btrim(so.title), '[[:space:]]+', ' ', 'g')) =
          lower(regexp_replace(btrim(incoming.title), '[[:space:]]+', ' ', 'g'))
    RETURNING so.current_status_verification
  )
  SELECT
    count(*)::integer,
    count(*) FILTER (WHERE current_status_verification = 'verified_open')::integer,
    count(*) FILTER (WHERE current_status_verification = 'verified_not_open')::integer,
    count(*) FILTER (WHERE current_status_verification = 'unverified')::integer
  INTO v_updated, v_verified_open, v_verified_not_open, v_inconclusive
  FROM updated;

  RETURN jsonb_build_object(
    'updated', v_updated,
    'verified_open', v_verified_open,
    'verified_not_open', v_verified_not_open,
    'inconclusive', v_inconclusive
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_reconcile_canadabuys_records(jsonb, integer, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_reconcile_canadabuys_records(jsonb, integer, text)
  TO service_role;