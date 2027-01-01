-- Store tender-specific official notice links separately from the shared CSV provenance URL.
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
  v_unverified integer := 0;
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
        ELSE so.current_status_verification
      END,
      current_status_checked_at = CASE
        WHEN incoming.is_open IS NULL THEN so.current_status_checked_at
        ELSE now()
      END,
      deadline_at = COALESCE(incoming.deadline_at, so.deadline_at),
      canada_buys_notice_url = CASE
        WHEN incoming.notice_url ~* '^https://canadabuys[.]canada[.]ca/[^?#]+' THEN incoming.notice_url
        ELSE NULL
      END,
      match_explanation = COALESCE(so.match_explanation, '{}'::jsonb)
        || jsonb_build_object(
          'source_verification',
          jsonb_build_object(
            'attempted_at', now(),
            'method', 'official_canadabuys_csv_reference_and_title_match',
            'outcome', CASE
              WHEN incoming.is_open IS TRUE THEN 'verified_open'
              WHEN incoming.is_open IS FALSE THEN 'verified_not_open'
              ELSE 'unverified'
            END,
            'source_host', 'canadabuys.canada.ca',
            'http_status', p_http_status,
            'content_type', p_content_type,
            'reference_match', true,
            'title_match', true,
            'detail', CASE
              WHEN incoming.is_open IS TRUE THEN 'Official CanadaBuys reference/title matched; tender status is Open and a valid future closing date exists. Bidder eligibility remains unverified.'
              WHEN incoming.is_open IS FALSE THEN 'Official CanadaBuys reference/title matched; source explicitly indicates a non-open or expired tender. Bidder eligibility remains unverified.'
              ELSE 'Official CanadaBuys reference/title matched, but status or closing-date evidence is insufficient to classify the notice as open or closed. The inconclusive attempt is recorded without changing the last status decision or refreshing its freshness timestamp.'
            END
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
    RETURNING incoming.is_open AS incoming_is_open
  )
  SELECT
    count(*)::integer,
    count(*) FILTER (WHERE incoming_is_open IS TRUE)::integer,
    count(*) FILTER (WHERE incoming_is_open IS FALSE)::integer,
    count(*) FILTER (WHERE incoming_is_open IS NULL)::integer
  INTO v_updated, v_verified_open, v_verified_not_open, v_unverified
  FROM updated;

  RETURN jsonb_build_object(
    'updated', v_updated,
    'verified_open', v_verified_open,
    'verified_not_open', v_verified_not_open,
    'unverified', v_unverified
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_reconcile_canadabuys_records(jsonb, integer, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_reconcile_canadabuys_records(jsonb, integer, text)
  TO service_role;
