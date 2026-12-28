-- Remove the single-workspace/single-user assumptions from application preparation.
-- Preparation is opt-in per applicant profile and only runs for active workspace
-- members with a source-verified listing whose current status was verified open
-- within the last seven days. This migration does not enable any profile or cron.

CREATE OR REPLACE FUNCTION public.velora_application_preparation_is_enabled()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.application_profiles AS ap
    WHERE ap.auto_prepare_enabled IS TRUE
  );
$function$;

REVOKE ALL ON FUNCTION public.velora_application_preparation_is_enabled()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_application_preparation_is_enabled()
  TO service_role;

CREATE OR REPLACE FUNCTION public.velora_requeue_verified_application_preparation_jobs()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_count integer := 0;
BEGIN
  UPDATE public.application_preparation_jobs AS j
  SET available_at = now(),
      last_error = NULL,
      updated_at = now()
  FROM public.job_applications AS ja
  JOIN public.application_profiles AS ap
    ON ap.user_id = ja.created_by
   AND ap.auto_prepare_enabled IS TRUE
  JOIN public.organization_members AS om
    ON om.organization_id = ja.organization_id
   AND om.user_id = ja.created_by
  JOIN public.sector_opportunities AS so
    ON so.id = coalesce(ja.source_opportunity_id, ja.opportunity_id)
   AND so.organization_id = ja.organization_id
  WHERE j.application_id = ja.id
    AND j.organization_id = ja.organization_id
    AND ja.created_by IS NOT NULL
    AND ja.status = 'Queued'
    AND j.status = 'queued'
    AND j.attempts < j.max_attempts
    AND j.available_at >= '2099-01-01T00:00:00Z'::timestamptz
    AND ja.source_url ~* '^https?://'
    AND ja.cv_document_id IS NOT NULL
    AND so.source_verified IS TRUE
    AND so.current_status_verification = 'verified_open'
    AND so.current_status_checked_at >= now() - interval '7 days'
    AND so.current_status_checked_at <= now();
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_requeue_verified_application_preparation_jobs()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_requeue_verified_application_preparation_jobs()
  TO service_role;

CREATE OR REPLACE FUNCTION public.velora_claim_application_preparation_jobs(
  p_limit integer DEFAULT 10,
  p_worker text DEFAULT 'velora-worker'
)
RETURNS TABLE(job_id uuid, application_id uuid, organization_id uuid, attempt integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
BEGIN
  IF p_limit < 1 OR p_limit > 50 THEN
    RAISE EXCEPTION 'p_limit must be between 1 and 50';
  END IF;

  INSERT INTO public.application_preparation_jobs AS apj (organization_id, application_id)
  SELECT ja.organization_id, ja.id
  FROM public.job_applications AS ja
  JOIN public.application_profiles AS ap
    ON ap.user_id = ja.created_by
   AND ap.auto_prepare_enabled IS TRUE
  JOIN public.organization_members AS om
    ON om.organization_id = ja.organization_id
   AND om.user_id = ja.created_by
  JOIN public.sector_opportunities AS so
    ON so.id = coalesce(ja.source_opportunity_id, ja.opportunity_id)
   AND so.organization_id = ja.organization_id
  WHERE ja.created_by IS NOT NULL
    AND ja.status = 'Queued'
    AND coalesce(ja.source_opportunity_id, ja.opportunity_id) IS NOT NULL
    AND ja.source_url ~* '^https?://'
    AND ja.cv_document_id IS NOT NULL
    AND so.source_verified IS TRUE
    AND so.current_status_verification = 'verified_open'
    AND so.current_status_checked_at >= now() - interval '7 days'
    AND so.current_status_checked_at <= now()
  ON CONFLICT ON CONSTRAINT application_preparation_jobs_organization_id_application_id_key
  DO NOTHING;

  RETURN QUERY
  WITH picked AS (
    SELECT j.id
    FROM public.application_preparation_jobs AS j
    JOIN public.job_applications AS ja
      ON ja.id = j.application_id
     AND ja.organization_id = j.organization_id
    JOIN public.application_profiles AS ap
      ON ap.user_id = ja.created_by
     AND ap.auto_prepare_enabled IS TRUE
    JOIN public.organization_members AS om
      ON om.organization_id = ja.organization_id
     AND om.user_id = ja.created_by
    JOIN public.sector_opportunities AS so
      ON so.id = coalesce(ja.source_opportunity_id, ja.opportunity_id)
     AND so.organization_id = ja.organization_id
    WHERE j.available_at <= now()
      AND j.attempts < j.max_attempts
      AND (
        j.status IN ('queued','failed')
        OR (j.status='preparing' AND j.locked_at < now()-interval '10 minutes')
      )
      AND ja.status = 'Queued'
      AND ja.source_url ~* '^https?://'
      AND ja.cv_document_id IS NOT NULL
      AND so.source_verified IS TRUE
      AND so.current_status_verification = 'verified_open'
      AND so.current_status_checked_at >= now() - interval '7 days'
    AND so.current_status_checked_at <= now()
    ORDER BY j.created_at
    FOR UPDATE OF j SKIP LOCKED
    LIMIT p_limit
  ), claimed AS (
    UPDATE public.application_preparation_jobs AS j
    SET status='preparing',
        attempts=j.attempts+1,
        locked_at=now(),
        locked_by=left(coalesce(p_worker,'velora-worker'),120),
        updated_at=now()
    FROM picked
    WHERE j.id=picked.id
    RETURNING j.id AS claimed_id,
      j.application_id AS claimed_application_id,
      j.organization_id AS claimed_organization_id,
      j.attempts AS claimed_attempt
  )
  SELECT c.claimed_id,c.claimed_application_id,c.claimed_organization_id,c.claimed_attempt
  FROM claimed AS c;
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_claim_application_preparation_jobs(integer,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_claim_application_preparation_jobs(integer,text)
  TO service_role;

COMMENT ON FUNCTION public.velora_application_preparation_is_enabled() IS
  'Returns true when at least one applicant has explicitly enabled automatic preparation; queue claims remain per-user and per-workspace.';
COMMENT ON FUNCTION public.velora_requeue_verified_application_preparation_jobs() IS
  'Releases deferred preparation jobs only for opted-in workspace members with fresh, source-verified open opportunities.';
COMMENT ON FUNCTION public.velora_claim_application_preparation_jobs(integer,text) IS
  'Claims bounded preparation jobs across workspaces, restricted to opted-in applicant owners and fresh source-verified open opportunities.';
