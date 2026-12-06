-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_clause_build_v1(p_analysis jsonb, p_release_code text DEFAULT 'runtime-structural-v1.11'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_layer jsonb;
begin
  v_layer:=public.build_clause_layer_v1(p_analysis,p_release_code);
  return jsonb_set(p_analysis,'{language_graph,clause_build_v1}',v_layer,true);
end;
$function$
