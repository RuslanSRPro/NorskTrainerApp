-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_chain text, p_item_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_same_card_primary_items_v1(p_job_id uuid, p_chain text, p_item_ids uuid[])
 RETURNS TABLE(item_id uuid, primary_item_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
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
        AND private.d10_expression_item_enrichable_v2(i))
    SELECT a.id, coalesce((SELECT e.id FROM eligible e WHERE e.expression_id = a.expression_id ORDER BY e.id LIMIT 1), a.id)
    FROM asked a;
  ELSE
    RAISE EXCEPTION 'UNSUPPORTED_SAME_CARD_CHAIN: %', p_chain;
  END IF;
END
$function$
