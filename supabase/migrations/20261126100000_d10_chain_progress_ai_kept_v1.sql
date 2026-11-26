-- 20261126100000_d10_chain_progress_ai_kept_v1.sql (C-1123-40)
-- job-enrichment-batch-worker now records 'ai_kept' when the AI step only reviewed and kept an existing translation /
-- example (G7, example keep - one cheap review) instead of generating a new one. The job window counts it as a known
-- AI outcome like the other codes (the label "ШІ переклав: N" still counts only new translations). Only this list
-- changes; the body is the live text otherwise. Guard: stops when the live text is not the expected one.
SET lock_timeout = '5s';
DO $guard$
BEGIN
  IF position($q$'ai_written', 'ai_example_written', 'ai_not_needed'$q$ IN pg_get_functiondef('public.get_job_chain_progress(uuid)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'C-1123-40: get_job_chain_progress is not the expected version - nothing changed';
  END IF;
END
$guard$;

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
    SELECT i.id, i.lexeme_id, i.expression_id, i.match_type, i.current_stage, i.status, l.pos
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
           count(*)::int AS claimed,
           -- C-1114-13: what AI really did (outcome codes of the AI chains)
           count(*) FILTER (WHERE s.outcome_code = 'ai_written')::int AS ai_written,
           count(*) FILTER (WHERE s.outcome_code IN ('ai_written', 'ai_example_written', 'ai_kept', 'ai_not_needed'))::int AS ai_known
    FROM private.d10_job_enrichment_item_state_v1 s
    WHERE s.job_id = p_job_id
      AND (NOT v_stage2 OR EXISTS (SELECT 1 FROM items x WHERE x.id = s.item_id))
    GROUP BY s.chain
  ),
  supervisor AS (
    SELECT p.enrichment_chain_index, p.enrichment_offsets, p.stage
    FROM public.pipeline_supervisor_state p
    WHERE p.job_id = p_job_id
  ),
  chains AS (
    SELECT c.chain_index, c.chain_key, c.display_label,
      CASE
        WHEN c.chain_key = 'ordbokene' THEN e.ordbokene
        WHEN c.chain_key IN ('naob', 'naob_synonyms', 'expression_translation', 'expression_ai_fallback') THEN e.expressions
        -- C-1115-03: the Lexin example chain works on word cards too (it showed all items until it started)
        WHEN c.chain_key IN ('lexeme_translation', 'translation_reorder', 'translation_canonicalization',
                             'lexin_example_translation') THEN e.word_cards
        WHEN c.chain_key IN ('authoritative', 'authoritative_ai_fallback') THEN e.word_items
        WHEN c.chain_key = 'forms' THEN e.form_cards
        ELSE (SELECT count(*)::int FROM items)
      END AS planned,
      coalesce(lg.finished, 0) AS finished,
      coalesce(lg.claimed, 0) AS claimed,
      coalesce(lg.ai_written, 0) AS ai_written,
      coalesce(lg.ai_known, 0) AS ai_known,
      (
        coalesce((SELECT stage FROM supervisor) IN ('done','needs_manual_review'), (SELECT status FROM job_row) IN ('done','completed'))
        OR c.chain_index < coalesce((SELECT enrichment_chain_index FROM supervisor), 0)
      ) AS chain_passed
    FROM public.pipeline_enrichment_chains c
    CROSS JOIN estimate e
    LEFT JOIN ledger lg ON lg.chain = c.chain_key
  ),
  -- C-1115-01: the source checks (verification of words AND expressions by the five sources) as the first row;
  -- an item is counted when its checks are finished (it left the source_checks stage)
  checks AS (
    SELECT count(*) FILTER (WHERE match_type = 'token')::int AS words,
           count(*) FILTER (WHERE match_type = 'token' AND current_stage IS DISTINCT FROM 'source_checks')::int AS words_done,
           count(*) FILTER (WHERE match_type <> 'token' OR match_type IS NULL)::int AS exprs,
           count(*) FILTER (WHERE (match_type <> 'token' OR match_type IS NULL)
                              AND current_stage IS DISTINCT FROM 'source_checks')::int AS exprs_done
    FROM items
  ),
  -- C-1115-02: how many items each main dictionary confirmed (an article or a registered record of the whole unit)
  confirmed AS (
    SELECT count(DISTINCT sc.item_id) FILTER (WHERE sc.source = 'Ordbokene')::int AS ordbokene,
           count(DISTINCT sc.item_id) FILTER (WHERE sc.source = 'NAOB')::int AS naob,
           -- C-1123-22: confirmations split into words and expressions
           count(DISTINCT sc.item_id) FILTER (WHERE sc.source = 'Ordbokene' AND x.match_type = 'token')::int AS ordbokene_words,
           count(DISTINCT sc.item_id) FILTER (WHERE sc.source = 'Ordbokene' AND x.match_type IS DISTINCT FROM 'token')::int AS ordbokene_exprs,
           count(DISTINCT sc.item_id) FILTER (WHERE sc.source = 'NAOB' AND x.match_type = 'token')::int AS naob_words,
           count(DISTINCT sc.item_id) FILTER (WHERE sc.source = 'NAOB' AND x.match_type IS DISTINCT FROM 'token')::int AS naob_exprs
    FROM public.lexeme_source_checks sc
    JOIN items x ON x.id = sc.item_id
    WHERE sc.source IN ('Ordbokene', 'NAOB') AND sc.status IN ('done', 'partial') AND sc.found IS TRUE
      AND (sc.registered_entry IS TRUE OR sc.whole_unit_match IS TRUE)
  )
  SELECT -1, 'source_checks'::text,
    -- C-1123-22: one fact per line (the app shows the first line as the title)
    'Перевірка джерел' || E'\n' || 'Слова ' || k.words_done || '/' || k.words || ' · Вирази ' || k.exprs_done || '/' || k.exprs
      || E'\n' || 'Ordbøkene підтвердив: слова ' || (SELECT ordbokene_words FROM confirmed) || ' · вирази ' || (SELECT ordbokene_exprs FROM confirmed)
      || E'\n' || 'NAOB підтвердив: слова ' || (SELECT naob_words FROM confirmed) || ' · вирази ' || (SELECT naob_exprs FROM confirmed),
    k.words_done + k.exprs_done, k.words + k.exprs,
    coalesce(s.stage = 'orchestrator' AND (SELECT status FROM job_row) NOT IN ('failed','cancelled') AND (s.stage IS NOT NULL OR (SELECT status FROM job_row) NOT IN ('done','completed')), false),
    (k.words_done + k.exprs_done >= k.words + k.exprs) AND coalesce(s.stage, 'done') <> 'orchestrator'
  FROM checks k LEFT JOIN supervisor s ON true
  UNION ALL
  SELECT
    ch.chain_index,
    ch.chain_key,
    -- C-1114-13: an AI chain shows how many items AI really translated (the rest had their translations)
    CASE WHEN ch.ai_known > 0 THEN ch.display_label || ' · ШІ переклав: ' || ch.ai_written
         ELSE ch.display_label END AS display_label,
    ch.finished AS done_count,
    CASE WHEN ch.chain_passed AND ch.claimed > 0 THEN ch.claimed
         WHEN ch.chain_passed THEN ch.finished
         ELSE greatest(ch.planned, ch.claimed) END AS total_count,
    coalesce((ch.chain_index = s.enrichment_chain_index)
      AND coalesce(s.stage, 'enrichment') = 'enrichment'   -- C-1115-01: the checks row is the current one then
      AND (SELECT status FROM job_row) NOT IN ('failed','cancelled') AND (s.stage IS NOT NULL OR (SELECT status FROM job_row) NOT IN ('done','completed')), false) AS is_current,
    (
      ch.chain_passed
      OR coalesce((s.enrichment_offsets->>ch.chain_key)::int, 0) >= greatest(ch.planned, ch.claimed)
    ) AS is_complete
  FROM chains ch
  LEFT JOIN supervisor s ON true
  ORDER BY 1;
END;
$function$;
