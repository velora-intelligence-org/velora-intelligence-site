\set ON_ERROR_STOP on

CREATE TABLE public.velora_global_source_intake (
  id uuid PRIMARY KEY,
  connector_state text NOT NULL,
  next_check_at timestamptz,
  CONSTRAINT velora_global_source_intake_connector_state_check
    CHECK (connector_state = ANY (ARRAY[
      'not_assessed','queued','healthy_unconnected','connected',
      'auth_required','rate_limited','degraded','blocked','error'
    ]::text[]))
);

\ir ../migrations/20261230010000_canadabuys_claim_lease_recovery.sql

DO $test$
BEGIN
  INSERT INTO public.velora_global_source_intake(id,connector_state,next_check_at)
  VALUES ('00000000-0000-0000-0000-000000000001','running',now()+interval '30 minutes');
  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes
    WHERE schemaname='public'
      AND tablename='velora_global_source_intake'
      AND indexname='velora_global_source_intake_running_lease_idx'
  ) THEN
    RAISE EXCEPTION 'running lease index was not created';
  END IF;
END
$test$;

DROP TABLE public.velora_global_source_intake;
