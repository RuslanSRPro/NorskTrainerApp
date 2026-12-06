-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_relation text, p_predicate_id text, p_clause_id text
CREATE OR REPLACE FUNCTION public.grammar_validation_edge_count_v2(p_analysis jsonb, p_relation text, p_predicate_id text DEFAULT NULL::text, p_clause_id text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select count(*)::integer
from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,dependency_build_v2,dependencies}','[]'::jsonb)) d
where d->>'relation'=p_relation
  and (p_predicate_id is null or d->>'predicate_id'=p_predicate_id or d->>'source_id'=p_predicate_id or d->>'target_id'=p_predicate_id)
  and (p_clause_id is null or d->>'clause_id'=p_clause_id or d->>'target_id'=p_clause_id);
$function$
