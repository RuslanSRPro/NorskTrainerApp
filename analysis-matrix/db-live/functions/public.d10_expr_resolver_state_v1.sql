-- live definition (pg_get_functiondef), overloads: 1

-- args: p_norm text, p_own_article_id bigint, p_parent_article_ids bigint[]
CREATE OR REPLACE FUNCTION public.d10_expr_resolver_state_v1(p_norm text, p_own_article_id bigint, p_parent_article_ids bigint[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_expr uuid;
  v_parent jsonb;
  v_art bigint;
BEGIN
  SELECT x.id INTO v_expr FROM public.expression_catalog x
  WHERE x.normalized_key = lower(btrim(p_norm)) ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
  IF v_expr IS NULL AND p_own_article_id IS NOT NULL THEN
    SELECT c.promoted_expression_id INTO v_expr FROM public.ordbokene_expression_candidates c
    WHERE c.candidate_article_id = p_own_article_id AND upper(c.candidate_dictionary_code) = 'BM'
      AND c.promoted_expression_id IS NOT NULL
    ORDER BY c.created_at LIMIT 1;
  END IF;
  FOREACH v_art IN ARRAY coalesce(p_parent_article_ids, '{}'::bigint[]) LOOP
    v_parent := public.d10_expr_resolver_head_card_v1(v_art);
    IF v_parent IS NOT NULL THEN
      v_parent := v_parent || jsonb_build_object('article_id', v_art);
      EXIT;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('expression_id', v_expr, 'parent', v_parent);
END
$function$
