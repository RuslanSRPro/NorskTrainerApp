-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_dependency_build_v2(p_analysis jsonb, p_release_code text DEFAULT 'runtime-structural-v1.12'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_layer jsonb;
begin
  v_layer:=public.resolve_dependency_build_v2(p_analysis,p_release_code);
  return jsonb_set(p_analysis,'{language_graph,dependency_build_v2}',v_layer,true);
end;
$function$
