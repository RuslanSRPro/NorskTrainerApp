-- 888_c1201_11_rollback_and_probe_v1.sql  (02.12.2026)
-- C-1201-11 broke the promotion of job 5bd9b367 (all 10 items stayed in source_checks). This file:
--  1) PROBE: runs the binding for that job's items inside a sub-transaction that is always rolled back and shows the
--     exact error (nothing is kept);
--  2) ROLLBACK: restores the promotion text saved before C-1201-11 (private.d10_c120111_backup_v1) - the binding
--     function stays but is no longer called.
SET lock_timeout = '5s'; SET statement_timeout = '60s';
CREATE TEMP TABLE c120111_probe(step text, detail text) ON COMMIT DROP;

DO $do$
DECLARE v_ids uuid[]; v_err text; v_state text; v_ctx text;
BEGIN
  SELECT array_agg(i.id) INTO v_ids FROM public.lexeme_processing_items i
  WHERE i.job_id = '5bd9b367-324f-4396-8897-9afd805ef86e' AND i.current_stage = 'source_checks';
  INSERT INTO c120111_probe VALUES ('items in source_checks', coalesce(cardinality(v_ids), 0)::text);
  BEGIN
    INSERT INTO c120111_probe VALUES ('bind result (rolled back)',
      private.d10_bind_orphan_expression_items_v1('5bd9b367-324f-4396-8897-9afd805ef86e', v_ids)::text);
    RAISE EXCEPTION 'C120111_PROBE_ROLLBACK';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT, v_state = RETURNED_SQLSTATE, v_ctx = PG_EXCEPTION_CONTEXT;
    IF v_err <> 'C120111_PROBE_ROLLBACK' THEN
      INSERT INTO c120111_probe VALUES ('bind ERROR', v_state || ': ' || v_err || ' | ' || left(v_ctx, 600));
    END IF;
  END;
END $do$;

-- restore the promotion text from before C-1201-11
DO $do$
DECLARE v_old text;
BEGIN
  SELECT payload INTO v_old FROM private.d10_c120111_backup_v1
  WHERE key = 'fn:' || 'public.promote_verification_results_for_job(uuid,integer)'::regprocedure::text;
  IF v_old IS NULL THEN RAISE EXCEPTION 'C120111_BACKUP_MISSING'; END IF;
  IF position('d10_bind_orphan_expression_items_v1' in v_old) > 0 THEN RAISE EXCEPTION 'C120111_BACKUP_IS_PATCHED'; END IF;
  EXECUTE v_old;
END $do$;

SELECT step AS part, detail FROM c120111_probe
UNION ALL
SELECT 'promotion restored (binding no longer called)',
  (position('d10_bind_orphan_expression_items_v1' in
     pg_get_functiondef('public.promote_verification_results_for_job(uuid,integer)'::regprocedure)) = 0)::text;
