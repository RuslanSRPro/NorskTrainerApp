-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_construction_recognition_v1(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_layer jsonb; v_graph jsonb:=coalesce(p_analysis->'language_graph','{}'::jsonb);
begin
  v_layer:=public.resolve_construction_recognition_v1(p_analysis,p_release_code);
  v_graph:=jsonb_set(v_graph,'{construction_recognition_v1}',v_layer,true);
  return jsonb_set(p_analysis,'{language_graph}',v_graph,true);
end;
$function$
