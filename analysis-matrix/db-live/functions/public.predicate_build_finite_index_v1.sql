-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_start integer, p_end integer
CREATE OR REPLACE FUNCTION public.predicate_build_finite_index_v1(p_analysis jsonb, p_start integer, p_end integer)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select nullif(c->>'finite_token_index','')::integer from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,clauses}','[]'::jsonb)) c
where nullif(c->>'finite_token_index','')::integer between p_start and p_end order by nullif(c->>'finite_token_index','')::integer limit 1;
$function$
