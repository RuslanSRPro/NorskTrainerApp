BEGIN;
CREATE OR REPLACE FUNCTION private.d10_expression_item_enrichable_v2(i public.lexeme_processing_items)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO pg_catalog, public, private AS $rule$
  SELECT i.current_stage = 'semantic_audit' OR (
    i.current_stage = 'admission_gate' AND (
      EXISTS (SELECT 1 FROM private.d10_job_family_injections_v1 f
              WHERE f.job_id=i.job_id AND f.expression_id=i.expression_id AND f.item_id=i.id)
      OR (
        i.status='done' AND i.result_summary->>'admission_status'='weak_evidence_only'
        AND i.result_summary->>'card_check_incomplete'='false'
        AND EXISTS (
          SELECT 1 FROM public.expression_catalog e
          JOIN public.lexemes l ON l.id=e.lexeme_id
          WHERE e.id=i.expression_id AND l.dictionary_status='active'
        )
      )
    )
  );
$rule$;
REVOKE ALL ON FUNCTION private.d10_expression_item_enrichable_v2(public.lexeme_processing_items) FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.d10_family_enrichment_items_page_v1(
  p_job_id uuid, p_offset integer, p_limit integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private'
AS $body$
DECLARE v_total integer; v_rows jsonb;
BEGIN
  IF p_job_id IS NULL OR p_offset IS NULL OR p_offset < 0
     OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'INVALID_FAMILY_ENRICHMENT_PAGE';
  END IF;
  SELECT count(*) INTO v_total FROM public.lexeme_processing_items i
  WHERE i.job_id=p_job_id AND i.expression_id IS NOT NULL
    AND i.match_type='expression'
    AND private.d10_expression_item_enrichable_v2(i);
  SELECT coalesce(jsonb_agg(to_jsonb(page) ORDER BY page.id), '[]'::jsonb)
    INTO v_rows FROM (
      SELECT i.id,i.expression_id,i.normalized_lemma,i.surface_form,i.match_type,i.current_stage
      FROM public.lexeme_processing_items i
      WHERE i.job_id=p_job_id AND i.expression_id IS NOT NULL
        AND i.match_type='expression'
        AND private.d10_expression_item_enrichable_v2(i)
      ORDER BY i.id OFFSET p_offset LIMIT p_limit
    ) page;
  RETURN jsonb_build_object('ok',true,'items',v_rows,'total',v_total);
END;
$body$;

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
        AND private.d10_expression_item_enrichable_v2(i))
    SELECT a.id, coalesce((SELECT e.id FROM eligible e WHERE e.expression_id = a.expression_id ORDER BY e.id LIMIT 1), a.id)
    FROM asked a;
  ELSE
    RAISE EXCEPTION 'UNSUPPORTED_SAME_CARD_CHAIN: %', p_chain;
  END IF;
END
$f$;
COMMIT;
