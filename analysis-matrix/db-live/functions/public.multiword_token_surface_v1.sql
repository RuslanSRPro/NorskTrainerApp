-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_token_index integer
CREATE OR REPLACE FUNCTION public.multiword_token_surface_v1(p_analysis jsonb, p_token_index integer)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select lower(x->>'surface') from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb)) x
where nullif(x->>'token_index','')::int=p_token_index limit 1;
$function$
