-- 20261114170000_d10_job_stage_progress_v1  (C-1114-10, step 7 server part, decided 14.11.2026)
-- Progress of a two-stage job with REAL numbers per stage:
--  * get_job_stage_progress_v1: per stage a percent by steps (source checks up to 30 %, the 12 chains up to 90 %,
--    completion check / resolver up to 100 %; it only grows inside a stage), the current step and chain, and the
--    items by kind with how many finished their checks: stage 1 - words, expressions, homonyms (R9 cards and
--    part-of-speech clones); stage 2 - family 360, synonyms. overall_percent: stage 1 = 0-50, stage 2 = 50-100
--    (one-stage jobs 0-100), so the current app no longer shows the percent falling back.
--  * get_job_chain_progress: in stage 2 the chain counts cover only the stage-2 items.

CREATE OR REPLACE FUNCTION public.get_job_stage_progress_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_job record;
  v_sup record;
  v_stage2_running boolean;
  v_job_stage integer;
  v_done boolean;
  v_two_stage boolean;
  v_chain_total integer;
  v_chain_label text;
  v_chain_key text;
  v_frac numeric := 0;
  v_cur_total integer := 0;
  v_cur_done integer := 0;
  v_step text;
  v_pct numeric := 0;
  v_s1 jsonb;
  v_s2 jsonb;
  v_overall numeric;
BEGIN
  SELECT j.id, j.status, j.input_type, coalesce(j.summary, '{}'::jsonb) AS summary INTO v_job
  FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT p.stage, p.enrichment_chain_index, coalesce(p.enrichment_offsets, '{}'::jsonb) AS offs INTO v_sup
  FROM public.pipeline_supervisor_state p WHERE p.job_id = p_job_id;

  v_done := coalesce(v_sup.stage, '') IN ('done', 'needs_manual_review')
            OR v_job.status IN ('completed', 'needs_manual_review', 'failed', 'cancelled');
  v_stage2_running := coalesce(v_sup.offs->>'__d10_stage2_v1__', '') = '1';
  v_job_stage := CASE WHEN v_stage2_running OR v_job.summary->>'job_stage' = '2' THEN 2 ELSE 1 END;
  v_two_stage := coalesce(v_job.input_type, '') <> 'synonym_candidate'
                 AND (v_job_stage = 2 OR NOT v_done);
  SELECT count(*) INTO v_chain_total FROM public.pipeline_enrichment_chains;

  -- items of the job by stage and kind; checked = the source checks / promotion of the item are finished
  WITH it AS (
    SELECT i.id, i.status,
      CASE
        WHEN EXISTS (SELECT 1 FROM private.d10_job_stage2_items_v1 s WHERE s.item_id = i.id) THEN 'synonyms'
        WHEN EXISTS (SELECT 1 FROM private.d10_job_family_injections_v1 fi
                     WHERE fi.job_id = i.job_id AND fi.expression_id = i.expression_id) THEN 'family'
        WHEN i.result_summary->>'match_strategy' = 'homograph_card' OR i.result_summary ? 'cloned_from_item_id'
          THEN 'homonyms'
        WHEN i.match_type = 'expression' OR i.expression_id IS NOT NULL THEN 'expressions'
        ELSE 'words'
      END AS kind
    FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id
  ), agg AS (
    SELECT kind, count(*)::int AS total,
      count(*) FILTER (WHERE status IN ('done', 'failed', 'skipped', 'partial'))::int AS checked
    FROM it GROUP BY kind
  )
  SELECT
    jsonb_build_object(
      'words', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'words'), '{"total":0,"checked":0}'),
      'expressions', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'expressions'), '{"total":0,"checked":0}'),
      'homonyms', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'homonyms'), '{"total":0,"checked":0}')),
    jsonb_build_object(
      'family', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'family'), '{"total":0,"checked":0}'),
      'synonyms', coalesce((SELECT jsonb_build_object('total', total, 'checked', checked) FROM agg WHERE kind = 'synonyms'), '{"total":0,"checked":0}')),
    coalesce((SELECT sum(total) FROM agg WHERE (kind IN ('family', 'synonyms')) = (v_job_stage = 2)), 0)::int,
    coalesce((SELECT sum(checked) FROM agg WHERE (kind IN ('family', 'synonyms')) = (v_job_stage = 2)), 0)::int
  INTO v_s1, v_s2, v_cur_total, v_cur_done;

  -- the current chain and how far it is for the items of the current stage
  SELECT c.chain_key, c.display_label INTO v_chain_key, v_chain_label
  FROM public.pipeline_enrichment_chains c WHERE c.chain_index = coalesce(v_sup.enrichment_chain_index, 0);
  IF coalesce(v_sup.stage, '') = 'enrichment' AND v_chain_key IS NOT NULL THEN
    SELECT CASE WHEN count(*) = 0 THEN 0
                ELSE count(*) FILTER (WHERE s.status IN ('done', 'no_data', 'failed'))::numeric / count(*) END
      INTO v_frac
    FROM private.d10_job_enrichment_item_state_v1 s
    WHERE s.job_id = p_job_id AND s.chain = v_chain_key
      AND public.d10_item_stage2_v1(s.item_id) = (v_job_stage = 2);
  END IF;

  IF v_done THEN
    v_step := 'done'; v_pct := 100;
  ELSIF coalesce(v_sup.stage, '') = 'orchestrator' OR v_sup.stage IS NULL THEN
    v_step := 'checks';
    v_pct := CASE WHEN v_cur_total > 0 THEN 30.0 * v_cur_done / v_cur_total ELSE 0 END;
  ELSIF v_sup.stage = 'enrichment' THEN
    v_step := 'chains';
    v_pct := 30 + 60.0 * (least(coalesce(v_sup.enrichment_chain_index, 0), v_chain_total) + least(v_frac, 1))
             / greatest(v_chain_total, 1);
  ELSIF v_sup.stage = 'audit' THEN
    v_step := CASE WHEN coalesce(v_sup.offs->>'__d10_stage2_resolver_wait_v1__', '') = '1' THEN 'resolver' ELSE 'audit' END;
    v_pct := CASE WHEN v_step = 'resolver' THEN 95 ELSE 90 END;
  ELSE
    v_step := coalesce(v_sup.stage, 'checks'); v_pct := 0;
  END IF;
  v_pct := round(least(greatest(v_pct, 0), 100));

  v_overall := CASE
    WHEN v_done THEN 100
    WHEN NOT v_two_stage THEN v_pct
    WHEN v_job_stage = 2 THEN 50 + v_pct / 2
    ELSE v_pct / 2 END;

  RETURN jsonb_build_object(
    'job_stage', v_job_stage,
    'two_stage', v_two_stage,
    'overall_percent', round(v_overall),
    'step', v_step,
    'chain_index', coalesce(v_sup.enrichment_chain_index, 0),
    'chain_total', v_chain_total,
    'chain_label', v_chain_label,
    'stage1', jsonb_build_object(
      'state', CASE WHEN v_job_stage = 2 OR v_done THEN 'done' ELSE 'running' END,
      'percent', CASE WHEN v_job_stage = 2 OR v_done THEN 100 ELSE v_pct END,
      'completed_at', v_job.summary->>'stage1_completed_at',
      'items', v_s1),
    'stage2', jsonb_build_object(
      'state', CASE WHEN v_done AND v_job_stage = 2 THEN 'done' WHEN v_job_stage = 2 THEN 'running'
                    WHEN v_done THEN 'skipped' ELSE 'waiting' END,
      'percent', CASE WHEN v_done AND v_job_stage = 2 THEN 100 WHEN v_job_stage = 2 THEN v_pct ELSE 0 END,
      'items', v_s2,
      'synonyms', v_job.summary->'stage2_synonyms'));
END
$function$;
REVOKE ALL ON FUNCTION public.get_job_stage_progress_v1(uuid) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.get_job_stage_progress_v1(uuid) FROM anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.get_job_stage_progress_v1(uuid) TO service_role';
  END IF;
END $$;
CREATE OR REPLACE FUNCTION public.get_job_chain_progress(p_job_id uuid)
 RETURNS TABLE(chain_index integer, chain_key text, display_label text, done_count integer, total_count integer, is_current boolean, is_complete boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
-- d10_counter_v1 (15.10.2026): numbers from the per-item ledger.
-- C-1114-10: while stage 2 runs, only its items count (stage 1 had its own numbers)
DECLARE
  v_stage2 boolean;
BEGIN
  SELECT coalesce(p.enrichment_offsets->>'__d10_stage2_v1__', '') = '1' INTO v_stage2
  FROM public.pipeline_supervisor_state p WHERE p.job_id = p_job_id;
  v_stage2 := coalesce(v_stage2, false);
  RETURN QUERY
  WITH job_row AS (
    SELECT j.id, j.status FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id
  ),
  items AS (
    SELECT i.id, i.lexeme_id, i.expression_id, i.match_type, i.current_stage, l.pos
    FROM public.lexeme_processing_items i
    LEFT JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE i.job_id = p_job_id
      AND (NOT v_stage2 OR public.d10_item_stage2_v1(i.id))
  ),
  estimate AS (
    SELECT
      -- ordbokene: promoted words and expressions (family admission included)
      (SELECT count(*) FROM items WHERE current_stage IN ('semantic_audit', 'admission_gate')
         AND (lexeme_id IS NOT NULL OR expression_id IS NOT NULL))::int AS ordbokene,
      -- expression chains: one per expression item
      (SELECT count(*) FROM items WHERE expression_id IS NOT NULL)::int AS expressions,
      -- word chains deduplicated by card (Lexin, reorder, canonicalization)
      (SELECT count(DISTINCT lexeme_id) FROM items WHERE current_stage = 'semantic_audit'
         AND match_type = 'token' AND lexeme_id IS NOT NULL)::int AS word_cards,
      -- word chains per item (authoritative, AI for words)
      (SELECT count(*) FROM items WHERE current_stage = 'semantic_audit'
         AND match_type = 'token' AND lexeme_id IS NOT NULL)::int AS word_items,
      -- forms: cards of verbs, nouns, adjectives, determiners
      (SELECT count(DISTINCT lexeme_id) FROM items WHERE current_stage = 'semantic_audit'
         AND match_type = 'token' AND lexeme_id IS NOT NULL
         AND pos IN ('verb', 'noun', 'adjective', 'determiner'))::int AS form_cards
  ),
  ledger AS (
    SELECT s.chain,
           count(*) FILTER (WHERE s.status IN ('done', 'no_data', 'failed'))::int AS finished,
           count(*)::int AS claimed
    FROM private.d10_job_enrichment_item_state_v1 s
    WHERE s.job_id = p_job_id
      AND (NOT v_stage2 OR EXISTS (SELECT 1 FROM items x WHERE x.id = s.item_id))
    GROUP BY s.chain
  ),
  supervisor AS (
    SELECT p.enrichment_chain_index, p.enrichment_offsets
    FROM public.pipeline_supervisor_state p
    WHERE p.job_id = p_job_id
  ),
  chains AS (
    SELECT c.chain_index, c.chain_key, c.display_label,
      CASE
        WHEN c.chain_key = 'ordbokene' THEN e.ordbokene
        WHEN c.chain_key IN ('naob', 'naob_synonyms', 'expression_translation', 'expression_ai_fallback') THEN e.expressions
        WHEN c.chain_key IN ('lexeme_translation', 'translation_reorder', 'translation_canonicalization') THEN e.word_cards
        WHEN c.chain_key IN ('authoritative', 'authoritative_ai_fallback') THEN e.word_items
        WHEN c.chain_key = 'forms' THEN e.form_cards
        ELSE (SELECT count(*)::int FROM items)
      END AS planned,
      coalesce(lg.finished, 0) AS finished,
      coalesce(lg.claimed, 0) AS claimed,
      (
        (SELECT status FROM job_row) IN ('done', 'completed')
        OR c.chain_index < coalesce((SELECT enrichment_chain_index FROM supervisor), 0)
      ) AS chain_passed
    FROM public.pipeline_enrichment_chains c
    CROSS JOIN estimate e
    LEFT JOIN ledger lg ON lg.chain = c.chain_key
  )
  SELECT
    ch.chain_index,
    ch.chain_key,
    ch.display_label,
    ch.finished AS done_count,
    CASE WHEN ch.chain_passed AND ch.claimed > 0 THEN ch.claimed
         WHEN ch.chain_passed THEN ch.finished
         ELSE greatest(ch.planned, ch.claimed) END AS total_count,
    coalesce((ch.chain_index = s.enrichment_chain_index)
      AND (SELECT status FROM job_row) NOT IN ('done', 'completed'), false) AS is_current,
    (
      ch.chain_passed
      OR coalesce((s.enrichment_offsets->>ch.chain_key)::int, 0) >= greatest(ch.planned, ch.claimed)
    ) AS is_complete
  FROM chains ch
  LEFT JOIN supervisor s ON true
  ORDER BY ch.chain_index;
END;
$function$;
