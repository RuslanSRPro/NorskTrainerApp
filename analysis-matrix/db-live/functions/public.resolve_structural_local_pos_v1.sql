-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb
CREATE OR REPLACE FUNCTION public.resolve_structural_local_pos_v1(p_analysis jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_tokens jsonb := coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb);
  v_morph jsonb := coalesce(p_analysis#>'{language_graph,morphology_v1}','[]'::jsonb);
  v_token jsonb;
  v_morph_item jsonb;
  v_out jsonb := '[]'::jsonb;
  v_idx integer;
begin
  for v_token in
    select t from jsonb_array_elements(v_tokens) t order by (t->>'token_index')::integer
  loop
    v_idx := (v_token->>'token_index')::integer;
    select m into v_morph_item
    from jsonb_array_elements(v_morph) m
    where (m->>'token_index')::integer=v_idx
    limit 1;
    v_out := v_out || jsonb_build_array(
      public.resolve_local_pos_token_v1(v_token,coalesce(v_morph_item,'{}'::jsonb),'[]'::jsonb)
    );
  end loop;
  return v_out;
end;
$function$
