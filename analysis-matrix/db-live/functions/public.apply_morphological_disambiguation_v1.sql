-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb
CREATE OR REPLACE FUNCTION public.apply_morphological_disambiguation_v1(p_analysis jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_morph jsonb;
begin
  v_morph:=public.resolve_structural_morphology_v1(p_analysis);
  p_analysis:=jsonb_set(p_analysis,'{language_graph,morphology_v1}',v_morph,true);
  return p_analysis||jsonb_build_object('morphological_disambiguation',jsonb_build_object('contract','morphological-disambiguation-v1','resolver','resolve_structural_morphology_v1','compatibility_surface','language_graph.morph_resolutions retained unchanged'));
end;
$function$
