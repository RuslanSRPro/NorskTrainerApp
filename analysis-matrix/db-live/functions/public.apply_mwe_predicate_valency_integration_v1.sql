-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_mwe_predicate_valency_integration_v1(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  a jsonb := p_analysis;
  base_pred jsonb := coalesce(p_analysis#>'{language_graph,predicate_build_v1}','{}'::jsonb);
  base_clause jsonb := coalesce(p_analysis#>'{language_graph,clause_build_v1}','{}'::jsonb);
  integrated jsonb;
begin
  integrated := public.build_mwe_predicate_valency_integration_v1(a,p_release_code);
  a := jsonb_set(a,'{language_graph,predicate_build_v1_base}',base_pred,true);
  a := jsonb_set(a,'{language_graph,clause_build_v1_base}',base_clause,true);
  a := jsonb_set(a,'{language_graph,mwe_predicate_valency_v1}',coalesce(integrated->'mwe_integration','{}'::jsonb),true);
  a := jsonb_set(a,'{language_graph,predicate_build_v1}',integrated,true);
  a := public.apply_clause_build_v1(a,p_release_code);
  return a;
end;
$function$
