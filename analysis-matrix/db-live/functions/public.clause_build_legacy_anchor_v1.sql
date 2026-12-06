-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_finite_index integer
CREATE OR REPLACE FUNCTION public.clause_build_legacy_anchor_v1(p_analysis jsonb, p_finite_index integer)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select x from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,clauses}','[]'::jsonb)) x where nullif(x->>'finite_token_index','')::integer=p_finite_index order by x->>'id' limit 1;
$function$
