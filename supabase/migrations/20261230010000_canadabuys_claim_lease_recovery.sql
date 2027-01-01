-- Add an explicit running state so a crashed daily importer can be reclaimed after its lease.
-- next_check_at is a short lease only while connector_state='running'; successful runs
-- restore it to the approved daily refresh schedule.
BEGIN;

ALTER TABLE public.velora_global_source_intake
  DROP CONSTRAINT IF EXISTS velora_global_source_intake_connector_state_check;

ALTER TABLE public.velora_global_source_intake
  ADD CONSTRAINT velora_global_source_intake_connector_state_check
  CHECK (connector_state = ANY (ARRAY[
    'not_assessed','queued','healthy_unconnected','connected','running',
    'auth_required','rate_limited','degraded','blocked','error'
  ]::text[]));

CREATE INDEX IF NOT EXISTS velora_global_source_intake_running_lease_idx
  ON public.velora_global_source_intake (next_check_at)
  WHERE connector_state = 'running';

COMMIT;
