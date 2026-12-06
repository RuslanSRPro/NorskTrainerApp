-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb
CREATE OR REPLACE FUNCTION public.pronoun_golden_observe_v1(p_analysis jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
  select jsonb_build_object(
    'clauses', jsonb_array_length(coalesce(p_analysis#>'{language_graph,clauses}', '[]'::jsonb)),
    'subject', p_analysis#>'{language_graph,clauses,0,subject_token_index}',
    'authority_status', p_analysis#>'{language_graph,pronoun_subject_authority_v1,status}',
    'authority_reason', p_analysis#>'{language_graph,pronoun_subject_authority_v1,reason}',
    'subject_of_sources', (
      select coalesce(jsonb_agg((d->>'source_token_index')::int order by (d->>'source_token_index')::int), '[]'::jsonb)
      from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,rule_execution_plane_v1,dependency_pattern_executions}', '[]'::jsonb)) e
      cross join lateral jsonb_array_elements(coalesce(e->'dependencies', '[]'::jsonb)) d
      where e->>'relation' = 'subject_of' and d->>'relation' = 'subject_of')
  );
$function$
