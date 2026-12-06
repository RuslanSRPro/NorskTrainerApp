-- live definition (pg_get_functiondef), overloads: 1

-- args: p_map jsonb, p_token_index integer, p_evidence jsonb
CREATE OR REPLACE FUNCTION public.structural_pos_append_evidence_v1(p_map jsonb, p_token_index integer, p_evidence jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v_current jsonb:=coalesce(p_map->p_token_index::text,'[]'::jsonb);
begin
  if not (v_current @> jsonb_build_array(p_evidence)) then
    v_current:=v_current||jsonb_build_array(p_evidence);
  end if;
  return jsonb_set(coalesce(p_map,'{}'::jsonb),array[p_token_index::text],v_current,true);
end;
$function$
