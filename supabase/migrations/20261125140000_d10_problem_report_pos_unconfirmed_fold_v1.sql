-- C-1123-30 (25.11.2026, agreed): a card whose part of speech the fresh check did not confirm (C-1113-18, grey) has
-- ONE row in the job problem report: "pos_unconfirmed". Its consequences (no translation / en / example / example
-- translation, and the AI path that ended in SELECTED_BM_ARTICLE_REQUIRED / POS_SCOPED_SOURCE_MISSING) are folded
-- into that row's detail ("| also: ..."), so the report no longer shows one cause as five problems. Nothing is hidden:
-- every folded reason is listed in the detail. Other reasons of the card (real AI rejections, highlights) stay rows.
-- The AI chain skips such items (job-enrichment-batch-worker, same change). Patched by the live text (Q4), exact
-- anchor once (the same anchor C-1121-15 used); re-run safe.
BEGIN;
DO $patch$
DECLARE old_def text; needle text := '  RETURN QUERY SELECT DISTINCT o.lemma'; addition text;
BEGIN
  SELECT replace(pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure), chr(13), '') INTO old_def;
  IF position('C-1123-30 pos_unconfirmed fold' IN old_def) > 0 THEN RAISE NOTICE 'C-1123-30: already patched'; RETURN; END IF;
  IF (length(old_def) - length(replace(old_def, needle, ''))) / length(needle) <> 1 THEN
    RAISE EXCEPTION 'C-1123-30: problem report anchor must match exactly once - nothing changed';
  END IF;
  addition := $add$
  -- C-1123-30 pos_unconfirmed fold: one row per grey card whose part of speech is not confirmed; its consequences
  -- are listed in the detail instead of separate rows
  WITH gone AS (
    DELETE FROM d10_jp_out o
    WHERE o.lexeme_id IS NOT NULL
      AND EXISTS (SELECT 1 FROM d10_jp_out p WHERE p.reason = 'pos_unconfirmed' AND p.lexeme_id = o.lexeme_id)
      AND (o.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
           OR (o.reason IN ('ai_rejected', 'no_unique_article', 'enrichment_error')
               AND coalesce(o.detail, '') ~ 'SELECTED_BM_ARTICLE_REQUIRED|POS_SCOPED_SOURCE_MISSING'))
    RETURNING o.lexeme_id, o.reason)
  UPDATE d10_jp_out p SET detail = coalesce(p.detail, '') || ' | also: ' || g.list
  FROM (SELECT lexeme_id, string_agg(DISTINCT reason, ', ' ORDER BY reason) list FROM gone GROUP BY lexeme_id) g
  WHERE p.reason = 'pos_unconfirmed' AND p.lexeme_id = g.lexeme_id;

$add$;
  EXECUTE replace(old_def, needle, addition || needle);
END $patch$;
COMMIT;
