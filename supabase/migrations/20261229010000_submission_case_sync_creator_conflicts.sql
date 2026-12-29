-- Keep the real source-sync RPC compatible with the creator-scoped unique key.
-- Preserve the installed function body and change only its five conflict arbiters.
DO $migration$
DECLARE
  v_definition text;
  v_old text := 'on conflict(organization_id,application_type,source_table,source_record_id)';
  v_new text := 'on conflict(organization_id,created_by,application_type,source_table,source_record_id)';
  v_count integer;
BEGIN
  SELECT pg_get_functiondef('public.velora_sync_submission_cases()'::regprocedure)
    INTO v_definition;

  IF v_definition IS NULL THEN
    RAISE EXCEPTION 'velora_sync_submission_cases() is missing';
  END IF;

  v_count := (length(v_definition) - length(replace(v_definition, v_old, ''))) / length(v_old);
  IF v_count <> 5 THEN
    RAISE EXCEPTION 'Expected five legacy creator-unscoped conflict targets; found %', v_count;
  END IF;

  v_definition := replace(v_definition, v_old, v_new);
  IF position(v_old in v_definition) > 0 THEN
    RAISE EXCEPTION 'Legacy conflict target remains after rewrite';
  END IF;

  EXECUTE v_definition;
END
$migration$;

COMMENT ON FUNCTION public.velora_sync_submission_cases() IS
  'Synchronizes only the authenticated creator own source rows; all five upserts use creator-scoped conflict identity.';
