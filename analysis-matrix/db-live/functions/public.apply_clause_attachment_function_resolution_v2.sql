-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_clause_attachment_function_resolution_v2(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_set(
  p_analysis,
  '{language_graph,clause_attachment_function_v1}',
  public.build_clause_attachment_function_resolution_v2(p_analysis,p_release_code),
  true
);
$function$
