-- Align opportunity preparation and CanadaBuys triage with the daily source refresh policy.
-- A listing must have a source-open check no older than 24 hours before it is released for preparation.
BEGIN;

CREATE OR REPLACE FUNCTION public.velora_refresh_canadabuys_triage_tasks()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_ready integer := 0;
  v_held integer := 0;
BEGIN
  UPDATE public.automation_jobs AS aj
  SET
    input_refs = jsonb_set(
      aj.input_refs,
      '{0}',
      COALESCE(aj.input_refs -> 0, '{}'::jsonb)
        || jsonb_build_object(
          'source_verified', so.source_verified,
          'current_status_verification', so.current_status_verification,
          'current_status_checked_at', so.current_status_checked_at,
          'deadline_at', so.deadline_at,
          'eligibility_status', so.eligibility_status,
          'source_url', so.source_url,
          'source_name', so.source_name,
          'title', so.title,
          'evidence_excerpt', so.evidence_excerpt,
          'eligibility_summary', so.eligibility_summary,
          'buyer_or_counterparty', so.buyer_or_counterparty,
          'country', so.country,
          'published_at', so.published_at,
          'source_record_id', so.source_record_id
        ),
      true
    ),
    instructions = replace(
      aj.instructions,
      'source_verified value (false)',
      'source_verified value (' || so.source_verified::text || ')'
    ),
    available_at = now(),
    last_error = NULL,
    updated_at = now()
  FROM public.sector_opportunities AS so
  WHERE aj.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    AND aj.source_opportunity_id = so.id
    AND aj.task_family = 'source_opportunity_triage'
    AND aj.status = 'queued'
    AND so.organization_id = aj.organization_id
    AND so.source_name = 'CanadaBuys — Open Tender Notices CSV'
    AND so.source_verified IS TRUE
    AND so.current_status_verification = 'verified_open'
    AND so.current_status_checked_at >= now() - interval '24 hours'
    AND so.current_status_checked_at <= now()
    AND jsonb_typeof(aj.input_refs) = 'array'
    AND jsonb_array_length(aj.input_refs) > 0
    AND (
      aj.input_refs -> 0 ->> 'source_verified' IS DISTINCT FROM so.source_verified::text
      OR aj.input_refs -> 0 ->> 'current_status_verification' IS DISTINCT FROM so.current_status_verification
      OR aj.input_refs -> 0 ->> 'current_status_checked_at' IS DISTINCT FROM so.current_status_checked_at::text
      OR aj.input_refs -> 0 ->> 'deadline_at' IS DISTINCT FROM so.deadline_at::text
      OR aj.instructions LIKE '%source_verified value (false)%'
      OR aj.available_at > now()
      OR aj.last_error LIKE 'WAITING_FOR_OFFICIAL_CANADABUYS_OPEN_STATUS%'
    );
  GET DIAGNOSTICS v_ready = ROW_COUNT;

  UPDATE public.automation_jobs AS aj
  SET
    available_at = '2099-12-31T23:59:59.000Z'::timestamptz,
    last_error = CASE
      WHEN so.source_verified IS NOT TRUE THEN
        'WAITING_FOR_OFFICIAL_CANADABUYS_OPEN_STATUS: source provenance is not verified.'
      WHEN so.current_status_verification IS DISTINCT FROM 'verified_open' THEN
        'WAITING_FOR_OFFICIAL_CANADABUYS_OPEN_STATUS: current tender status is not verified open.'
      WHEN so.current_status_checked_at IS NULL
        OR so.current_status_checked_at < now() - interval '24 hours'
        OR so.current_status_checked_at > now() THEN
        'WAITING_FOR_OFFICIAL_CANADABUYS_OPEN_STATUS: current status check is missing or stale.'
      ELSE
        'WAITING_FOR_OFFICIAL_CANADABUYS_OPEN_STATUS: source status did not pass the open-listing gate.'
    END,
    updated_at = now()
  FROM public.sector_opportunities AS so
  WHERE aj.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    AND aj.source_opportunity_id = so.id
    AND aj.task_family = 'source_opportunity_triage'
    AND aj.status = 'queued'
    AND so.organization_id = aj.organization_id
    AND so.source_name = 'CanadaBuys — Open Tender Notices CSV'
    AND jsonb_typeof(aj.input_refs) = 'array'
    AND jsonb_array_length(aj.input_refs) > 0
    AND NOT (
      so.source_verified IS TRUE
      AND so.current_status_verification = 'verified_open'
      AND so.current_status_checked_at IS NOT NULL
      AND so.current_status_checked_at >= now() - interval '24 hours'
      AND so.current_status_checked_at <= now()
    )
    AND (
      aj.available_at < '2099-01-01T00:00:00Z'::timestamptz
      OR aj.last_error IS DISTINCT FROM
        'WAITING_FOR_OFFICIAL_CANADABUYS_OPEN_STATUS: source status did not pass the open-listing gate.'
    );
  GET DIAGNOSTICS v_held = ROW_COUNT;

  RETURN jsonb_build_object(
    'queued_tasks_refreshed_and_released', v_ready,
    'tasks_held_pending_open_status', v_held
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_refresh_canadabuys_triage_tasks()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_refresh_canadabuys_triage_tasks()
  TO service_role;


REVOKE ALL ON FUNCTION public.velora_refresh_canadabuys_triage_tasks()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_refresh_canadabuys_triage_tasks()
  TO service_role;

CREATE OR REPLACE FUNCTION public.velora_requeue_verified_application_preparation_jobs()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_count integer := 0;
BEGIN
  UPDATE public.application_preparation_jobs AS j
  SET available_at = now(),
      last_error = NULL,
      updated_at = now()
  FROM public.job_applications AS ja
  JOIN public.sector_opportunities AS so
    ON so.id = ja.source_opportunity_id
   AND so.organization_id = ja.organization_id
  WHERE j.application_id = ja.id
    AND j.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    AND ja.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    AND ja.created_by = 'b07f388c-71a4-42d4-9656-71167f21a8fc'::uuid
    AND ja.status = 'Queued'
    AND j.status = 'queued'
    AND j.available_at >= '2099-01-01T00:00:00Z'::timestamptz
    -- Only release jobs held by the source-verification gate; preserve unrelated manual/legal/consent holds.
    AND j.last_error LIKE 'WAITING_FOR_SOURCE_VERIFICATION%'
    AND so.source_verified IS TRUE
    AND so.current_status_verification = 'verified_open'
    AND so.current_status_checked_at >= now() - interval '24 hours'
    AND so.current_status_checked_at <= now();
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_requeue_verified_application_preparation_jobs()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_requeue_verified_application_preparation_jobs()
  TO service_role;


COMMENT ON FUNCTION public.velora_requeue_verified_application_preparation_jobs() IS
  'Releases queued application preparation only when source provenance is verified and current-open status was checked within the last 24 hours.';

COMMENT ON FUNCTION public.velora_refresh_canadabuys_triage_tasks() IS
  'Refreshes CanadaBuys triage tasks only when the official tender status was checked within the last 24 hours.';

COMMIT;
