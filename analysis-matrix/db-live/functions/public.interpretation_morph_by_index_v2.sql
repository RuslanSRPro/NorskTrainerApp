-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_idx integer
CREATE OR REPLACE FUNCTION public.interpretation_morph_by_index_v2(p_analysis jsonb, p_idx integer)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select x from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,morphology_v1}','[]'::jsonb)) x
where nullif(x->>'token_index','')::integer=p_idx limit 1;
$function$
