-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb
CREATE OR REPLACE FUNCTION public.apply_local_pos_disambiguation_v1(p_analysis jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_pos jsonb;
begin
  v_pos := public.resolve_structural_local_pos_v1(p_analysis);
  p_analysis := jsonb_set(p_analysis,'{language_graph,local_pos_v1}',v_pos,true);
  return p_analysis || jsonb_build_object(
    'local_pos_disambiguation',jsonb_build_object(
      'contract','local-pos-disambiguation-v1',
      'resolver','resolve_structural_local_pos_v1',
      'compatibility_surface','existing token nrg_resolution and structural semantics retained unchanged'
    )
  );
end;
$function$
