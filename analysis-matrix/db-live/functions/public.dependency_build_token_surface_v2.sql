-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_idx integer
CREATE OR REPLACE FUNCTION public.dependency_build_token_surface_v2(p_analysis jsonb, p_idx integer)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select t->>'surface' from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb)) t
where nullif(t->>'token_index','')::integer=p_idx limit 1;
$function$
