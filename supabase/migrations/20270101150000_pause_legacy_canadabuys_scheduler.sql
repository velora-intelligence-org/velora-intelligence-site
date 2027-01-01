-- Stop the previously deployed CanadaBuys worker from making unguarded
-- requests while the rights-gated replacement is reviewed and deployed.
DO $pause_legacy_canadabuys$
DECLARE
  v_job_ids bigint[];
BEGIN
  SELECT array_agg(jobid ORDER BY jobid)
    INTO v_job_ids
  FROM cron.job
  WHERE jobname = 'velora-canadabuys-csv-import-daily'
    AND command ILIKE '%/functions/v1/velora-canadabuys-csv-connector%'
    AND position('"commit":true' in command) > 0;

  IF coalesce(cardinality(v_job_ids), 0) > 1 THEN
    RAISE EXCEPTION
      'Expected at most one legacy CanadaBuys scheduled importer, found %',
      cardinality(v_job_ids);
  END IF;

  IF cardinality(v_job_ids) = 1 THEN
    PERFORM cron.alter_job(job_id => v_job_ids[1], active => false);
  END IF;
END
$pause_legacy_canadabuys$;

COMMENT ON EXTENSION pg_cron IS
  'CanadaBuys legacy importer is paused until the rights-gated connector has passed staged validation and source permissions are separately approved.';
