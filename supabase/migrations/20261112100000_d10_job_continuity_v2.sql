-- D10_job_continuity_v2 (12.11.2026, agreed): a job that ran to the end is 'completed' with one list of problems.
--   1. public.d10_problem_cards_refresh_job_v1(job): refreshes the problem-card cache ("Problem words", triangle)
--      for the cards of ONE job only (pages of 50, never the whole list). Called by pipeline-supervisor when the
--      job ends. Uses the same lock as the 5-minute cron step: when the step runs, it skips (the cron catches up).
--   2. public.get_job_problem_items_v1(job): patched on its LIVE text (rule Q4), two parts added before the
--      final RETURN QUERY:
--        4) items that never got past the source checks (the orchestrator stage was skipped) -> 'not_processed';
--        6) steps and pages the supervisor skipped -> 'step_skipped' (detail = the step key).
--      The anchor must occur exactly once, otherwise nothing changes. A repeated run does nothing.
-- Rollback: CREATE OR REPLACE get_job_problem_items_v1 from analysis-matrix/db-live/functions/
--   public.get_job_problem_items_v1.sql (export of 12.11.2026); DROP FUNCTION public.d10_problem_cards_refresh_job_v1(uuid).

BEGIN;

CREATE OR REPLACE FUNCTION public.d10_problem_cards_refresh_job_v1(p_job_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private
SET statement_timeout = '20s'
AS $fn$
DECLARE
  v_ids uuid[];
  v_page uuid[];
  v_i integer;
  v_n integer := 0;
  v_k integer;
BEGIN
  IF p_job_id IS NULL THEN RAISE EXCEPTION 'INVALID_JOB_ID'; END IF;
  -- same lock as private.d10_problem_cards_refresh_step_v1: never two writers of the cache at once
  IF NOT pg_try_advisory_xact_lock(hashtextextended('d10_problem_cards_refresh_v1', 1111)) THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'refresh step running, the cron step catches up');
  END IF;

  SELECT coalesce(array_agg(q.c), '{}') INTO v_ids FROM (
    SELECT DISTINCT coalesce(i.lexeme_id, e.lexeme_id) AS c
    FROM public.lexeme_processing_items i
    LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
    WHERE i.job_id = p_job_id AND coalesce(i.lexeme_id, e.lexeme_id) IS NOT NULL
    LIMIT 1000) q;
  IF cardinality(v_ids) = 0 THEN
    RETURN jsonb_build_object('ok', true, 'cards', 0, 'problems_written', 0);
  END IF;

  FOR v_i IN 0 .. (cardinality(v_ids) - 1) / 50 LOOP
    v_page := v_ids[v_i * 50 + 1 : v_i * 50 + 50];
    DELETE FROM private.d10_problem_cards_cache_v1 WHERE lexeme_id = ANY (v_page);
    INSERT INTO private.d10_problem_cards_cache_v1 (lexeme_id, lemma, pos, display_form, homograph_key,
      missing_translation, missing_example, review_reason, legacy, deferred_by_policy, deferred_facets,
      synonym_status, synonym_checked_at, refreshed_at)
    SELECT c.lexeme_id, c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example,
      c.review_reason, c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at, now()
    FROM private.d10_problem_cards_chunk_v1(v_page) c
    ON CONFLICT (lexeme_id) DO NOTHING;
    GET DIAGNOSTICS v_k = ROW_COUNT;
    v_n := v_n + v_k;
  END LOOP;

  RETURN jsonb_build_object('ok', true, 'cards', cardinality(v_ids), 'problems_written', v_n);
END
$fn$;

REVOKE ALL ON FUNCTION public.d10_problem_cards_refresh_job_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_problem_cards_refresh_job_v1(uuid) TO service_role;

DO $mig$
DECLARE
  v_def text := pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure);
  v_anchor constant text :=
    '  RETURN QUERY SELECT DISTINCT o.lemma, o.kind, o.reason, o.detail, o.lexeme_id FROM d10_jp_out o';
  v_add constant text := $add$  -- D10_job_continuity_v2 (12.11.2026): parts the job ran past are problems too
  -- 4) items that never got past the source checks (the orchestrator stage was skipped)
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind, 'not_processed', it.stage, it.card
  FROM d10_jp_items it WHERE it.stage IN ('source_checks', 'surface_probe');

  -- 6) steps and pages the supervisor skipped (detail = the step key)
  INSERT INTO d10_jp_out
  SELECT '—', 'step', 'step_skipped', k.key, NULL::uuid
  FROM public.pipeline_supervisor_state s
  CROSS JOIN LATERAL jsonb_each(coalesce(to_jsonb(s.enrichment_offsets), '{}'::jsonb)) k
  WHERE s.job_id = p_job_id
    AND (starts_with(k.key, '__d10_skipped_page__')
      OR starts_with(k.key, '__d10_pre_admission_skipped_page__')
      OR starts_with(k.key, '__d10_audit_skipped__')
      OR k.key IN ('__d10_family_injection_skipped_v1__', '__d10_orchestrator_light_v2__',
                   '__d10_orchestrator_skipped_v2__'));

$add$;
  v_count integer;
BEGIN
  IF position('D10_job_continuity_v2' IN v_def) > 0 THEN
    RAISE NOTICE 'get_job_problem_items_v1: already patched, nothing changed';
    RETURN;
  END IF;
  v_count := (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor);
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'STOP: anchor found % times in get_job_problem_items_v1, nothing changed', v_count;
  END IF;
  EXECUTE replace(v_def, v_anchor, v_add || v_anchor);
  RAISE NOTICE 'get_job_problem_items_v1: patched (parts 4 and 6 added)';
END
$mig$;

COMMIT;

-- Report (the editor shows this last result)
SELECT 'get_job_problem_items_v1 patched' AS check_name,
       (position('D10_job_continuity_v2' IN pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure)) > 0)::text AS result
UNION ALL
SELECT 'd10_problem_cards_refresh_job_v1 exists',
       (to_regprocedure('public.d10_problem_cards_refresh_job_v1(uuid)') IS NOT NULL)::text;
