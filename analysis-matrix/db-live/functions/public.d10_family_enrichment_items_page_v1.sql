-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_offset integer, p_limit integer
CREATE OR REPLACE FUNCTION public.d10_family_enrichment_items_page_v1(p_job_id uuid, p_offset integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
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
$function$
