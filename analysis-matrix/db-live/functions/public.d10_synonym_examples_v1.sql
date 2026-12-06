-- live definition (pg_get_functiondef), overloads: 1

-- args: p_type text, p_id uuid
CREATE OR REPLACE FUNCTION public.d10_synonym_examples_v1(p_type text, p_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT coalesce(jsonb_agg(example_text ORDER BY example_text),'[]'::jsonb) FROM (
  SELECT DISTINCT btrim(e.example_text) example_text FROM public.entity_examples e
  WHERE e.language_code='nb' AND nullif(btrim(e.example_text),'') IS NOT NULL
   AND CASE WHEN p_type='expression' THEN e.expression_id=p_id ELSE e.lexeme_id=p_id AND e.expression_id IS NULL END
  ORDER BY 1 LIMIT 3
 ) x
$function$
