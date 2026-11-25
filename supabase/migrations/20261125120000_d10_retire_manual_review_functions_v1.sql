-- C-1123-28 (25.11.2026, agreed): retire the manual review tools of 06.10 (Edge ai-example-review,
-- ai-translation-review, moved to supabase/functions/_archive) and their SQL write functions. Nothing in the pipeline,
-- cron, other SQL functions or the app calls them; their job (review and bind an existing AI translation / example)
-- is done by the pipeline itself (ai-enrichment-worker G7, C-1116-09 / C-1117-36).
-- Guarded: (1) the three functions must exist with these exact signatures; (2) no OTHER function body in public /
-- private may mention their names; otherwise nothing is dropped (NOTICE). Before the drop the full live definitions
-- are saved in private.d10_retired_function_backup_v1 (restore = run the saved text). Re-run is safe (nothing left
-- to drop -> NOTICE). Data rows are not touched.
CREATE TABLE IF NOT EXISTS private.d10_retired_function_backup_v1 (
  signature text NOT NULL, definition text NOT NULL, change_id text NOT NULL,
  saved_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (signature, change_id));
REVOKE ALL ON private.d10_retired_function_backup_v1 FROM PUBLIC, anon, authenticated;

DO $mig$
DECLARE
  v_sigs text[] := ARRAY[
    'public.record_example_review_v1(uuid,uuid,text,text,text,text,timestamptz,text,jsonb)',
    'public.bind_reviewed_ai_example_v1(uuid,uuid,text,text,text,text,timestamptz,text,jsonb)',
    'public.bind_reviewed_ai_translation_v1(uuid,uuid,text,text,text,text,text,jsonb)'];
  v_sig text;
  v_oids oid[] := '{}';
  v_users text;
BEGIN
  FOREACH v_sig IN ARRAY v_sigs LOOP
    IF to_regprocedure(v_sig) IS NOT NULL THEN v_oids := v_oids || to_regprocedure(v_sig)::oid; END IF;
  END LOOP;
  IF cardinality(v_oids) = 0 THEN
    RAISE NOTICE 'C-1123-28: nothing to drop (already retired)';
    RETURN;
  END IF;
  IF cardinality(v_oids) <> 3 THEN
    RAISE NOTICE 'C-1123-28: expected 3 functions, found % - nothing dropped', cardinality(v_oids);
    RETURN;
  END IF;
  SELECT string_agg(n.nspname || '.' || p.proname, ', ' ORDER BY 1) INTO v_users
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname IN ('public', 'private') AND NOT (p.oid = ANY (v_oids)) AND p.prokind = 'f'
    AND (p.prosrc LIKE '%record_example_review_v1%' OR p.prosrc LIKE '%bind_reviewed_ai_example_v1%'
      OR p.prosrc LIKE '%bind_reviewed_ai_translation_v1%');
  IF v_users IS NOT NULL THEN
    RAISE NOTICE 'C-1123-28: still used by % - nothing dropped', v_users;
    RETURN;
  END IF;
  INSERT INTO private.d10_retired_function_backup_v1 (signature, definition, change_id)
  SELECT p.oid::regprocedure::text, pg_get_functiondef(p.oid), 'C-1123-28'
  FROM pg_proc p WHERE p.oid = ANY (v_oids)
  ON CONFLICT (signature, change_id) DO NOTHING;
  -- record_example_review_v1 calls bind_reviewed_ai_example_v1: drop the caller first
  FOREACH v_sig IN ARRAY v_sigs LOOP
    EXECUTE 'DROP FUNCTION ' || v_sig;
  END LOOP;
  RAISE NOTICE 'C-1123-28: dropped 3 functions, definitions saved in private.d10_retired_function_backup_v1';
END
$mig$;

-- check (one result): 3 saved definitions, 0 functions left
SELECT (SELECT count(*) FROM private.d10_retired_function_backup_v1 WHERE change_id = 'C-1123-28') AS saved_definitions,
       (SELECT count(*) FROM pg_proc WHERE proname IN ('record_example_review_v1', 'bind_reviewed_ai_example_v1',
          'bind_reviewed_ai_translation_v1')) AS functions_left;
