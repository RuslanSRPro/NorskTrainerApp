-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_construction_resolution_v1(p_analysis jsonb, p_release_code text DEFAULT 'runtime-structural-v1.9'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_resolution jsonb;
begin
  v_resolution:=public.resolve_constructions_v1(p_analysis,p_release_code);
  return jsonb_set(p_analysis,'{language_graph,construction_resolution_v1}',v_resolution,true);
end;
$function$
