-- C-1123-45 (26.11.2026): the job problem report (get_job_problem_items_v1) failed for EVERY job since C-1123-30
-- (25.11): "column reference lexeme_id is ambiguous". The fold step added by C-1123-30 groups the removed rows by
-- bare lexeme_id / reason, and these names are also the function's own output columns (RETURNS TABLE ... reason,
-- lexeme_id), so PL/pgSQL refuses the statement. The fold logic is unchanged; only the subquery is qualified.
-- Affected: the "Проблемні слова" report in the app's job history and the diagnostic query 711.
-- Patched by the live text, exact anchor once; re-run safe.
BEGIN;
DO $patch$
DECLARE
  old_def text;
  needle text := '(SELECT lexeme_id, string_agg(DISTINCT reason, '', '' ORDER BY reason) list FROM gone GROUP BY lexeme_id) g';
  fixed text := '(SELECT gg.lexeme_id, string_agg(DISTINCT gg.reason, '', '' ORDER BY gg.reason) list FROM gone gg GROUP BY gg.lexeme_id) g';
BEGIN
  SELECT replace(pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure), chr(13), '') INTO old_def;
  IF position(fixed IN old_def) > 0 THEN RAISE NOTICE 'C-1123-45: already fixed'; RETURN; END IF;
  IF (length(old_def) - length(replace(old_def, needle, ''))) / length(needle) <> 1 THEN
    RAISE EXCEPTION 'C-1123-45: anchor must match exactly once - nothing changed';
  END IF;
  EXECUTE replace(old_def, needle, fixed);
  RAISE NOTICE 'C-1123-45: problem report fold step fixed';
END $patch$;
COMMIT;
