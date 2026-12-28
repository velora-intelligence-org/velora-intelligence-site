-- Scope normalized submission-case source identity to the case creator.
-- The source sync RPC is SECURITY DEFINER and its source queries are creator-filtered.
-- A creator-scoped unique key prevents one member's sync from conflict-updating
-- another member's case row for the same workspace/source record.
DO $migration$
DECLARE
  v_constraint text;
BEGIN
  SELECT c.conname
    INTO v_constraint
  FROM pg_constraint c
  WHERE c.conrelid = 'public.velora_submission_cases'::regclass
    AND c.contype = 'u'
    AND (
      SELECT array_agg(a.attname::text ORDER BY k.ordinality)
      FROM unnest(c.conkey) WITH ORDINALITY AS k(attnum, ordinality)
      JOIN pg_attribute a
        ON a.attrelid = c.conrelid
       AND a.attnum = k.attnum
    ) = ARRAY['organization_id','application_type','source_table','source_record_id']::text[]
  LIMIT 1;

  IF v_constraint IS NOT NULL THEN
    EXECUTE format(
      'ALTER TABLE public.velora_submission_cases DROP CONSTRAINT %I',
      v_constraint
    );
  END IF;
END
$migration$;

DO $migration$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = 'public.velora_submission_cases'::regclass
      AND conname = 'velora_submission_cases_owner_source_key'
  ) THEN
    ALTER TABLE public.velora_submission_cases
      ADD CONSTRAINT velora_submission_cases_owner_source_key
      UNIQUE (organization_id, created_by, application_type, source_table, source_record_id);
  END IF;
END
$migration$;

COMMENT ON CONSTRAINT velora_submission_cases_owner_source_key
ON public.velora_submission_cases IS
  'Submission-case source identity is creator-scoped; SECURITY DEFINER syncs cannot overwrite another workspace member case.';
