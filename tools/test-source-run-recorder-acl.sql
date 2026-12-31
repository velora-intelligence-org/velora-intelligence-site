\set ON_ERROR_STOP on
DO $test$ BEGIN CREATE ROLE anon NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $test$;
DO $test$ BEGIN CREATE ROLE authenticated NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $test$;
DO $test$ BEGIN CREATE ROLE service_role NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $test$;
CREATE OR REPLACE FUNCTION public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) RETURNS uuid LANGUAGE sql AS $function$ SELECT gen_random_uuid() $function$;
GRANT EXECUTE ON FUNCTION public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) TO PUBLIC,anon,authenticated,service_role;
\ir ../supabase/migrations/20261227233000_restrict_source_run_recorder.sql
DO $test$
DECLARE v_signature text := 'public.record_sector_source_run(uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamp with time zone,timestamp with time zone)';
BEGIN
  IF has_function_privilege('anon',v_signature,'EXECUTE') THEN
    RAISE EXCEPTION 'anon must not execute source-run recorder';
  END IF;
  IF has_function_privilege('authenticated',v_signature,'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated must not execute source-run recorder';
  END IF;
  IF has_function_privilege('service_role',v_signature,'EXECUTE') THEN
    RAISE EXCEPTION 'service_role must not execute legacy member-authenticated source-run recorder';
  END IF;
END $test$;
SELECT 'source-run recorder service-role ACL test passed' AS result;
