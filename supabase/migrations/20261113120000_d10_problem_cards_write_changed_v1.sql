-- D10_problem_cards_write_changed_v1 (13.11.2026, plan item 2): the problem-card cache is written only where it changed,
-- and "recent cards" no longer scans the whole items table.
-- Found (510): private.d10_problem_cards_refresh_step_v1 (cron every 5 min): a) "recent" = scan of all
-- lexeme_processing_items by updated_at (no index) - 1 974 ms for 0 cards; c) card calculation 1 496 ms for 150 ids;
-- d) of 70 cache rows 0 really changed, but every step DELETEd and re-INSERTed all of them (13.11 07:50-10:14:
-- 10 769 inserts, 10 869 deletes). public.d10_problem_cards_refresh_job_v1 (12.11) does the same per job.
-- Now:
--  1) private.d10_problem_cards_apply_v1(ids): computes the cards (same d10_problem_cards_chunk_v1), deletes cache rows of
--     these ids that are no longer problems, inserts new ones, updates only rows whose values differ. Same final cache.
--  2) refresh_step "recent": items of jobs changed since the last step (lexeme_processing_jobs, small table) instead of
--     all items; a card changed without its job row changing is still caught by the cycle over the whole base.
--  3) refresh_step and refresh_job use apply_v1. "problems_written" in their reports = rows really changed.
-- Patched on the LIVE text (rule Q4, anchors compared without CR - rule Q4a); exactly one match or nothing changes;
-- a repeated run does nothing. Rollback: analysis-matrix/db-live/functions/private.d10_problem_cards_refresh_step_v1.sql,
-- supabase/migrations/20261112100000_d10_job_continuity_v2.sql (refresh_job).

CREATE OR REPLACE FUNCTION private.d10_problem_cards_apply_v1(p_ids uuid[])
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private'
AS $fn$
DECLARE
  v_n integer := 0;
BEGIN
  IF p_ids IS NULL OR cardinality(p_ids) = 0 THEN RETURN 0; END IF;
  WITH n AS MATERIALIZED (
    SELECT * FROM private.d10_problem_cards_chunk_v1(p_ids)
  ), del AS (
    DELETE FROM private.d10_problem_cards_cache_v1 c
    WHERE c.lexeme_id = ANY (p_ids) AND NOT EXISTS (SELECT 1 FROM n WHERE n.lexeme_id = c.lexeme_id)
    RETURNING 1
  ), up AS (
    INSERT INTO private.d10_problem_cards_cache_v1 AS c (lexeme_id, lemma, pos, display_form, homograph_key,
      missing_translation, missing_example, review_reason, legacy, deferred_by_policy, deferred_facets,
      synonym_status, synonym_checked_at, refreshed_at)
    SELECT n.lexeme_id, n.lemma, n.pos, n.display_form, n.homograph_key, n.missing_translation, n.missing_example,
      n.review_reason, n.legacy, n.deferred_by_policy, n.deferred_facets, n.synonym_status, n.synonym_checked_at, now()
    FROM n
    ON CONFLICT (lexeme_id) DO UPDATE SET
      lemma = excluded.lemma, pos = excluded.pos, display_form = excluded.display_form,
      homograph_key = excluded.homograph_key, missing_translation = excluded.missing_translation,
      missing_example = excluded.missing_example, review_reason = excluded.review_reason, legacy = excluded.legacy,
      deferred_by_policy = excluded.deferred_by_policy, deferred_facets = excluded.deferred_facets,
      synonym_status = excluded.synonym_status, synonym_checked_at = excluded.synonym_checked_at,
      refreshed_at = excluded.refreshed_at
    WHERE (c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example, c.review_reason,
           c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at)
      IS DISTINCT FROM
          (excluded.lemma, excluded.pos, excluded.display_form, excluded.homograph_key, excluded.missing_translation,
           excluded.missing_example, excluded.review_reason, excluded.legacy, excluded.deferred_by_policy,
           excluded.deferred_facets, excluded.synonym_status, excluded.synonym_checked_at)
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM del) + (SELECT count(*) FROM up) INTO v_n;
  RETURN v_n;
END
$fn$;
REVOKE ALL ON FUNCTION private.d10_problem_cards_apply_v1(uuid[]) FROM PUBLIC;

-- refresh_step: recent cards via changed jobs + apply_v1
DO $mig$
DECLARE
  v_def text := replace(pg_get_functiondef('private.d10_problem_cards_refresh_step_v1(integer,integer)'::regprocedure), E'\r', '');
  v_a1 constant text := replace($a$    WHERE i.updated_at > coalesce(v_cur.last_run_at, now() - interval '1 hour') - interval '1 minute'$a$, E'\r', '');
  v_n1 constant text := replace($n$    -- D10_problem_cards_write_changed_v1: items of jobs changed since the last step (no full scan of items)
    WHERE i.job_id IN (SELECT j.id FROM public.lexeme_processing_jobs j
                       WHERE j.updated_at > coalesce(v_cur.last_run_at, now() - interval '1 hour') - interval '1 minute')
      AND i.updated_at > coalesce(v_cur.last_run_at, now() - interval '1 hour') - interval '1 minute'$n$, E'\r', '');
  v_a2 constant text := replace($a$  DELETE FROM private.d10_problem_cards_cache_v1 WHERE lexeme_id = ANY (v_ids);
  INSERT INTO private.d10_problem_cards_cache_v1 (lexeme_id, lemma, pos, display_form, homograph_key,
    missing_translation, missing_example, review_reason, legacy, deferred_by_policy, deferred_facets,
    synonym_status, synonym_checked_at, refreshed_at)
  SELECT c.lexeme_id, c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example,
    c.review_reason, c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at, now()
  FROM private.d10_problem_cards_chunk_v1(v_ids) c
  ON CONFLICT (lexeme_id) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;$a$, E'\r', '');
  v_n2 constant text := replace($n$  -- D10_problem_cards_write_changed_v1: write only rows that changed (was: delete + insert all)
  v_n := private.d10_problem_cards_apply_v1(v_ids);$n$, E'\r', '');
  v_c1 integer; v_c2 integer;
BEGIN
  IF position('D10_problem_cards_write_changed_v1' IN v_def) > 0 THEN
    RAISE NOTICE 'd10_problem_cards_refresh_step_v1: already patched'; RETURN;
  END IF;
  v_c1 := (length(v_def) - length(replace(v_def, v_a1, ''))) / length(v_a1);
  v_c2 := (length(v_def) - length(replace(v_def, v_a2, ''))) / length(v_a2);
  IF v_c1 <> 1 OR v_c2 <> 1 THEN
    RAISE EXCEPTION 'STOP: anchors found %/% times in d10_problem_cards_refresh_step_v1, nothing changed', v_c1, v_c2;
  END IF;
  EXECUTE replace(replace(v_def, v_a1, v_n1), v_a2, v_n2);
  RAISE NOTICE 'd10_problem_cards_refresh_step_v1: patched';
END
$mig$;

-- refresh_job: apply_v1 per page of 50
DO $mig$
DECLARE
  v_def text := replace(pg_get_functiondef('public.d10_problem_cards_refresh_job_v1(uuid)'::regprocedure), E'\r', '');
  v_a constant text := replace($a$    DELETE FROM private.d10_problem_cards_cache_v1 WHERE lexeme_id = ANY (v_page);
    INSERT INTO private.d10_problem_cards_cache_v1 (lexeme_id, lemma, pos, display_form, homograph_key,
      missing_translation, missing_example, review_reason, legacy, deferred_by_policy, deferred_facets,
      synonym_status, synonym_checked_at, refreshed_at)
    SELECT c.lexeme_id, c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example,
      c.review_reason, c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at, now()
    FROM private.d10_problem_cards_chunk_v1(v_page) c
    ON CONFLICT (lexeme_id) DO NOTHING;
    GET DIAGNOSTICS v_k = ROW_COUNT;$a$, E'\r', '');
  v_n constant text := replace($n$    -- D10_problem_cards_write_changed_v1: write only rows that changed (was: delete + insert all)
    v_k := private.d10_problem_cards_apply_v1(v_page);$n$, E'\r', '');
  v_count integer;
BEGIN
  IF position('D10_problem_cards_write_changed_v1' IN v_def) > 0 THEN
    RAISE NOTICE 'd10_problem_cards_refresh_job_v1: already patched'; RETURN;
  END IF;
  v_count := (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a);
  IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: anchor found % times in d10_problem_cards_refresh_job_v1, nothing changed', v_count; END IF;
  EXECUTE replace(v_def, v_a, v_n);
  RAISE NOTICE 'd10_problem_cards_refresh_job_v1: patched';
END
$mig$;

SELECT 'refresh_step patched' AS check_name,
  (position('D10_problem_cards_write_changed_v1' IN pg_get_functiondef('private.d10_problem_cards_refresh_step_v1(integer,integer)'::regprocedure)) > 0)::text AS result
UNION ALL
SELECT 'refresh_job patched',
  (position('D10_problem_cards_write_changed_v1' IN pg_get_functiondef('public.d10_problem_cards_refresh_job_v1(uuid)'::regprocedure)) > 0)::text
UNION ALL
SELECT 'apply_v1 on the 150 ids of the current cycle page (expect 0 changed)',
  private.d10_problem_cards_apply_v1(ARRAY(
    SELECT l.id FROM public.lexemes l
    WHERE l.id > coalesce((SELECT last_id FROM private.d10_problem_cards_cursor_v1 WHERE singleton),
                          '00000000-0000-0000-0000-000000000000'::uuid)
    ORDER BY l.id LIMIT 150))::text;
