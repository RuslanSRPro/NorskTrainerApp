-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION public.get_expression_card_categories_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, category text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT DISTINCT ON (e.lexeme_id) e.lexeme_id, e.category
  FROM public.expression_catalog e
  WHERE e.lexeme_id = ANY (coalesce(p_lexeme_ids, '{}'::uuid[]))
    AND nullif(btrim(e.category), '') IS NOT NULL
  ORDER BY e.lexeme_id, e.category_updated_at DESC NULLS LAST, e.id;
$function$
