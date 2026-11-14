-- 20261114190000_d10_chain_labels_ai_count_v1  (C-1114-13, decided 14.11.2026; after 20261114180000)
-- Job window, chain table:
--  * chain names say what each chain does (was: "AI translation" for both AI chains, "verification" for the
--    authoritative check that only words go through);
--  * the AI chains show how many items AI really translated: job-enrichment-batch-worker records ai_written /
--    ai_example_written / ai_not_needed per item (the AI is not called when a translation exists, e.g. from Lexin).

UPDATE public.pipeline_enrichment_chains c SET display_label = v.label
FROM (VALUES
  ('ordbokene', 'Ordbøkene: статті слів і виразів'),
  ('naob', 'NAOB: статті виразів'),
  ('naob_synonyms', 'NAOB: синоніми виразів'),
  ('lexeme_translation', 'Отримання перекладів слів'),
  ('expression_translation', 'Отримання перекладів виразів'),
  ('authoritative', 'Верифікація слів (рівень довіри)'),
  ('expression_ai_fallback', 'Переклад ШІ для виразів без перекладу'),
  ('authoritative_ai_fallback', 'Переклад ШІ для слів без перекладу'),
  ('translation_reorder', 'Впорядкування перекладів'),
  ('translation_canonicalization', 'Канонізація перекладів'),
  ('forms', 'Форми слів'),
  ('lexin_example_translation', 'Переклади прикладів')
) AS v(key, label)
WHERE c.chain_key = v.key;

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
           count(*)::int AS claimed,
           -- C-1114-13: what AI really did (outcome codes of the AI chains)
           count(*) FILTER (WHERE s.outcome_code = 'ai_written')::int AS ai_written,
           count(*) FILTER (WHERE s.outcome_code IN ('ai_written', 'ai_example_written', 'ai_not_needed'))::int AS ai_known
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
      coalesce(lg.ai_written, 0) AS ai_written,
      coalesce(lg.ai_known, 0) AS ai_known,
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
    -- C-1114-13: an AI chain shows how many items AI really translated (the rest had their translations)
    CASE WHEN ch.ai_known > 0 THEN ch.display_label || ' · ШІ переклав: ' || ch.ai_written
         ELSE ch.display_label END AS display_label,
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
