-- 20261125180000_d10_same_card_primary_item_v1.sql (C-1123-34)
-- One AI pass per card per analysis. Found 25.11 (729, bry): one job had two items of the same card (the duplicate
-- "bryr" was redirected to "bry"); the AI chain sent both. The first pass wrote an accepted example (16:36), the
-- second (another page, audit rewrite) was rejected at 16:39 and its "AI rejected, for review" mark stayed on a card
-- that already had its accepted example. Twins in one page also went into one call ([bry, bry]); in the expression
-- chain two parts run in parallel, so twins could even run at the same time.
-- New: public.d10_same_card_primary_items_v1(job, chain, item ids) -> for every given item the PRIMARY item of its
-- card in this job = the first item (lowest id) of the same card that the chain would process itself (same rule
-- as the chain's own page: words - semantic_audit, token, part of speech not marked unconfirmed (C-1123-30);
-- expressions - the rule of d10_family_enrichment_items_page_v1). job-enrichment-batch-worker sends only primary
-- items; another item of the same card is recorded done / same_card_other_item without an AI call. Read only.
CREATE OR REPLACE FUNCTION public.d10_same_card_primary_items_v1(p_job_id uuid, p_chain text, p_item_ids uuid[])
RETURNS TABLE(item_id uuid, primary_item_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public, private AS $f$
BEGIN
  IF p_job_id IS NULL OR p_item_ids IS NULL OR cardinality(p_item_ids) > 200 THEN
    RAISE EXCEPTION 'INVALID_SAME_CARD_PRIMARY_REQUEST';
  END IF;
  IF p_chain = 'authoritative_ai_fallback' THEN
    RETURN QUERY
    WITH asked AS (
      SELECT i.id, i.lexeme_id FROM public.lexeme_processing_items i
      WHERE i.job_id = p_job_id AND i.id = ANY (p_item_ids) AND i.lexeme_id IS NOT NULL),
    eligible AS (
      SELECT i.id, i.lexeme_id FROM public.lexeme_processing_items i
      WHERE i.job_id = p_job_id AND i.lexeme_id IN (SELECT a.lexeme_id FROM asked a)
        AND i.current_stage = 'semantic_audit' AND i.match_type = 'token'
        AND coalesce(i.result_summary ->> 'card_pos_not_confirmed', '') <> 'true'
        AND coalesce(i.result_summary ->> 'card_action', '') <> 'pos_not_confirmed')
    SELECT a.id, coalesce((SELECT e.id FROM eligible e WHERE e.lexeme_id = a.lexeme_id ORDER BY e.id LIMIT 1), a.id)
    FROM asked a;
  ELSIF p_chain = 'expression_ai_fallback' THEN
    RETURN QUERY
    WITH asked AS (
      SELECT i.id, i.expression_id FROM public.lexeme_processing_items i
      WHERE i.job_id = p_job_id AND i.id = ANY (p_item_ids) AND i.expression_id IS NOT NULL),
    eligible AS (
      SELECT i.id, i.expression_id FROM public.lexeme_processing_items i
      WHERE i.job_id = p_job_id AND i.expression_id IN (SELECT a.expression_id FROM asked a)
        AND i.match_type = 'expression'
        AND (i.current_stage = 'semantic_audit' OR (i.current_stage = 'admission_gate' AND EXISTS (
          SELECT 1 FROM private.d10_job_family_injections_v1 ledger
          WHERE ledger.job_id = p_job_id AND ledger.expression_id = i.expression_id AND ledger.item_id = i.id))))
    SELECT a.id, coalesce((SELECT e.id FROM eligible e WHERE e.expression_id = a.expression_id ORDER BY e.id LIMIT 1), a.id)
    FROM asked a;
  ELSE
    RAISE EXCEPTION 'UNSUPPORTED_SAME_CARD_CHAIN: %', p_chain;
  END IF;
END
$f$;
REVOKE ALL ON FUNCTION public.d10_same_card_primary_items_v1(uuid, text, uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_same_card_primary_items_v1(uuid, text, uuid[]) TO service_role;
