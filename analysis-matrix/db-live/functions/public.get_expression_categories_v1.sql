-- live definition (pg_get_functiondef), overloads: 1

-- args: p_expression_ids uuid[]
CREATE OR REPLACE FUNCTION public.get_expression_categories_v1(p_expression_ids uuid[])
 RETURNS TABLE(expression_id uuid, category text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT e.id, e.category
  FROM public.expression_catalog e
  WHERE coalesce(cardinality(p_expression_ids), 0) BETWEEN 1 AND 300
    AND e.id = ANY (p_expression_ids)
$function$
