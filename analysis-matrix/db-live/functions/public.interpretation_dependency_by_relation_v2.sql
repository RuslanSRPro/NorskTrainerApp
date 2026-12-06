-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_relation text, p_predicate_id text
CREATE OR REPLACE FUNCTION public.interpretation_dependency_by_relation_v2(p_analysis jsonb, p_relation text, p_predicate_id text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select x from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,dependency_build_v2,dependencies}','[]'::jsonb)) x
where x->>'relation'=p_relation and (x->>'predicate_id'=p_predicate_id or x->>'source_id'=p_predicate_id or x->>'target_id'=p_predicate_id)
order by x->>'id' limit 1;
$function$
