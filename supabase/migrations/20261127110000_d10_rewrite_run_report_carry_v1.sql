-- R5 (27.11.2026): d10_rewrite_run_report_v1 - the example result shows what step 12 did with a carried AI translation
-- of a Lexin sentence in the run: review context unchanged (no AI call) / re-reviewed and kept / replaced / refused,
-- old kept / not checked. A Lexin pair (Lexin's own Ukrainian sentence) stays separate. Only the example label changes;
-- the rest of the function is the text of 20261127100000 (columns and arguments unchanged).
CREATE OR REPLACE FUNCTION public.d10_rewrite_run_report_v1(p_run_id uuid, p_batch integer DEFAULT NULL)
RETURNS TABLE(batch integer, lexeme_id uuid, expression_id uuid, lemma text, pos text, homograph_key text,
  item_created boolean, reached_enrichment boolean, chains_open integer, uk_result text, example_result text,
  refusal text, had_uk boolean, had_example boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
  WITH run AS (SELECT r.id, r.started_at, coalesce(r.finished_at, now()) ended FROM private.d10_rewrite_run_v1 r WHERE r.id = p_run_id),
  jobs AS (SELECT j.id FROM public.lexeme_processing_jobs j, run WHERE j.created_at >= run.started_at AND j.created_at <= run.ended),
  rc AS (SELECT c.* FROM private.d10_rewrite_run_card_v1 c WHERE c.run_id = p_run_id AND (p_batch IS NULL OR c.batch = p_batch)),
  it AS (
    SELECT i.id, i.job_id, coalesce(i.lexeme_id, x.lexeme_id) card_id, i.expression_id
    FROM public.lexeme_processing_items i JOIN jobs ON jobs.id = i.job_id
    LEFT JOIN public.expression_catalog x ON x.id = i.expression_id),
  st AS (
    SELECT s.item_id, count(*) n, count(*) FILTER (WHERE s.status IN ('processing', 'retry')) open
    FROM private.d10_job_enrichment_item_state_v1 s JOIN jobs ON jobs.id = s.job_id GROUP BY s.item_id)
  SELECT rc.batch, rc.lexeme_id, rc.expression_id, rc.lemma, rc.pos, rc.homograph_key,
    EXISTS (SELECT 1 FROM it WHERE it.card_id = rc.lexeme_id AND (rc.expression_id IS NULL OR it.expression_id IS NULL OR it.expression_id = rc.expression_id)),
    EXISTS (SELECT 1 FROM it JOIN st ON st.item_id = it.id WHERE it.card_id = rc.lexeme_id AND (rc.expression_id IS NULL OR it.expression_id IS NULL OR it.expression_id = rc.expression_id)),
    coalesce((SELECT sum(st.open)::integer FROM it JOIN st ON st.item_id = it.id WHERE it.card_id = rc.lexeme_id AND (rc.expression_id IS NULL OR it.expression_id IS NULL OR it.expression_id = rc.expression_id)), 0),
    -- the Ukrainian translation refreshed in the run: its origin, or "kept (not refreshed)", or none
    coalesce((SELECT CASE t.source WHEN 'lexin' THEN 'Lexin pair' WHEN 'manual_verified' THEN 'manual'
                WHEN 'ai_fallback' THEN 'AI ' || CASE WHEN t.enrichment_evidence ->> 'status' ILIKE '%no_article%'
                    OR t.enrichment_evidence ->> 'status' ILIKE '%no_definition%' THEN '(≈ / no article)' ELSE '(reviewed)' END
                ELSE t.source END
              FROM public.entity_translations t, run
              WHERE t.language_code = 'uk' AND nullif(btrim(t.translation), '') IS NOT NULL
                AND ((t.lexeme_id = rc.lexeme_id AND t.expression_id IS NULL) OR (rc.expression_id IS NOT NULL AND t.expression_id = rc.expression_id))
                AND (greatest(t.created_at, t.updated_at) >= run.started_at
                     OR (t.enrichment_evidence #>> '{review,reviewed_at}')::timestamptz >= run.started_at)
              ORDER BY CASE t.source WHEN 'manual_verified' THEN 0 WHEN 'lexin' THEN 1 WHEN 'ai_fallback' THEN 2 ELSE 3 END,
                       t.translation_rank NULLS LAST LIMIT 1),
             CASE WHEN EXISTS (SELECT 1 FROM public.entity_translations t
                    WHERE t.language_code = 'uk' AND nullif(btrim(t.translation), '') IS NOT NULL
                      AND ((t.lexeme_id = rc.lexeme_id AND t.expression_id IS NULL) OR (rc.expression_id IS NOT NULL AND t.expression_id = rc.expression_id)))
                  THEN 'kept (not refreshed in run)' ELSE 'none' END),
    -- a Norwegian example with a Ukrainian translation refreshed in the run (written, carried or reviewed again)
    coalesce((SELECT CASE e.source WHEN 'lexin' THEN CASE WHEN e.enrichment_evidence ? 'ai_translation'
                       THEN 'Lexin sentence, AI translation' || CASE WHEN e.enrichment_evidence -> 'ai_translation' ? 'carried_over_at'
                         -- R5: what step 12 did with the carried translation in THIS run
                         THEN CASE WHEN (e.enrichment_evidence #>> '{ai_translation,carry_check,checked_at}')::timestamptz >= run.started_at
                                THEN CASE e.enrichment_evidence #>> '{ai_translation,carry_check,status}'
                                  WHEN 'same_context' THEN ' carried, review context unchanged'
                                  WHEN 're_reviewed' THEN ' carried, re-reviewed in run'
                                  WHEN 'replaced' THEN ' carried, replaced in run'
                                  WHEN 'refused_kept' THEN ' carried, REFUSED in run (old kept)'
                                  ELSE ' carried (not checked in run)' END
                                ELSE ' carried (not checked in run)' END
                         ELSE '' END ELSE 'Lexin pair' END
                     WHEN 'ai_fallback' THEN 'AI example' ELSE e.source END
              FROM public.entity_examples e, run
              WHERE e.language_code = 'nb' AND coalesce(e.translation_uk, '') ~ '[[:alpha:]]'
                AND ((e.lexeme_id = rc.lexeme_id AND e.expression_id IS NULL) OR (rc.expression_id IS NOT NULL AND e.expression_id = rc.expression_id))
                AND greatest(e.created_at, e.updated_at) >= run.started_at
              ORDER BY CASE e.source WHEN 'manual_verified' THEN 0 WHEN 'lexin' THEN 1 ELSE 2 END LIMIT 1),
             CASE WHEN EXISTS (SELECT 1 FROM public.entity_examples e
                    WHERE e.language_code = 'nb' AND coalesce(e.translation_uk, '') ~ '[[:alpha:]]'
                      AND ((e.lexeme_id = rc.lexeme_id AND e.expression_id IS NULL) OR (rc.expression_id IS NOT NULL AND e.expression_id = rc.expression_id)))
                  THEN 'kept (not refreshed in run)' ELSE 'none' END),
    (SELECT r.reason FROM private.d10_ai_review_rejections_v1 r, run WHERE r.lexeme_id = rc.lexeme_id AND r.recorded_at >= run.started_at),
    rc.had_uk, rc.had_example
  FROM rc
$f$;
