-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_rebind_job_expression_roots_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_ids uuid[];
BEGIN
  SELECT array_agg(DISTINCT x.id) INTO v_ids FROM (
    SELECT i.expression_id AS id
    FROM public.lexeme_processing_items i
    WHERE i.job_id = p_job_id AND i.expression_id IS NOT NULL
    UNION
    SELECT c.promoted_expression_id
    FROM public.lexeme_processing_items i
    JOIN public.lexeme_headword_aliases_v2 a ON a.lexeme_id = i.lexeme_id AND a.is_active
    JOIN public.ordbokene_expression_candidates c
      ON c.parent_article_id = a.article_id AND lower(c.parent_dictionary_code) = a.dictionary_code
    WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL AND c.promoted_expression_id IS NOT NULL
  ) x WHERE x.id IS NOT NULL;
  IF coalesce(cardinality(v_ids), 0) = 0 THEN
    RETURN jsonb_build_object('bound', 0, 'no_card_yet', 0, 'failed', 0, 'errors', '[]'::jsonb);
  END IF;
  RETURN public.d10_rebind_expression_roots_v1(v_ids);
END;
$function$
