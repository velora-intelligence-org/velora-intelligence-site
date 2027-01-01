\set ON_ERROR_STOP on

CREATE SCHEMA cron;
CREATE TABLE cron.job (
  jobid bigint PRIMARY KEY,
  jobname text NOT NULL,
  command text NOT NULL,
  active boolean NOT NULL
);
CREATE FUNCTION cron.alter_job(
  job_id bigint,
  schedule text DEFAULT NULL,
  command text DEFAULT NULL,
  database text DEFAULT NULL,
  username text DEFAULT NULL,
  active boolean DEFAULT NULL
) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  UPDATE cron.job AS j
  SET active = coalesce($6, j.active)
  WHERE j.jobid = $1;
END;
$$;

INSERT INTO cron.job(jobid,jobname,command,active) VALUES
  (35,'velora-canadabuys-csv-import-daily',
   $$select net.http_post(url := 'https://example.supabase.co/functions/v1/velora-canadabuys-csv-connector', body := '{"commit":true}'::jsonb);$$,
   true),
  (36,'velora-other-source-daily',
   $$select net.http_post(url := 'https://example.supabase.co/functions/v1/other-source', body := '{"commit":true}'::jsonb);$$,
   true),
  (37,'velora-canadabuys-dry-run',
   $$select net.http_post(url := 'https://example.supabase.co/functions/v1/velora-canadabuys-csv-connector', body := '{"commit":false}'::jsonb);$$,
   true);

\ir ../migrations/20270101150000_pause_legacy_canadabuys_scheduler.sql

DO $assert$
BEGIN
  IF (SELECT active FROM cron.job WHERE jobid=35) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'Legacy CanadaBuys commit schedule was not paused';
  END IF;
  IF (SELECT active FROM cron.job WHERE jobid=36) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Unrelated source schedule was changed';
  END IF;
  IF (SELECT active FROM cron.job WHERE jobid=37) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Non-committing CanadaBuys dry-run schedule was changed';
  END IF;
END;
$assert$;

DROP SCHEMA cron CASCADE;
