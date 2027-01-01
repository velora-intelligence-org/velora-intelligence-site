-- Pause scheduled importers whose deployed Edge Function versions predate
-- the source-rights preflight now present on main. Re-enable only after the
-- reviewed replacement has been deployed and staged against live source rights.
DO $pause_legacy_scheduled_importers$
DECLARE
  v_target record;
  v_job_ids bigint[];
BEGIN
  FOR v_target IN
    SELECT * FROM (VALUES
      ('velora-canadabuys-csv-import-daily',
       '/functions/v1/velora-canadabuys-csv-connector', true),
      ('velora-freetender-discovery-30m',
       '/functions/v1/velora-scheduled-freetender-discovery', false),
      ('velora-nigeria-open-contracting-30m',
       '/functions/v1/velora-nigeria-open-contracting-discovery', false),
      ('velora-south-africa-etenders-daily',
       '/functions/v1/velora-south-africa-etenders-discovery', false)
    ) AS targets(job_name, endpoint_path, require_commit)
  LOOP
    SELECT array_agg(jobid ORDER BY jobid)
      INTO v_job_ids
    FROM cron.job
    WHERE jobname = v_target.job_name
      AND position(v_target.endpoint_path in command) > 0
      AND (
        NOT v_target.require_commit
        OR position('"commit":true' in command) > 0
      );

    IF coalesce(cardinality(v_job_ids), 0) > 1 THEN
      RAISE EXCEPTION
        'Expected at most one scheduled importer for %, found %',
        v_target.job_name, cardinality(v_job_ids);
    END IF;

    IF cardinality(v_job_ids) = 1 THEN
      PERFORM cron.alter_job(job_id => v_job_ids[1], active => false);
    END IF;
  END LOOP;
END
$pause_legacy_scheduled_importers$;
