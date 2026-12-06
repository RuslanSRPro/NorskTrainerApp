-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_v13(p_text text, p_release_code text DEFAULT 'runtime-structural-v1.13'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_doc jsonb; v_sentences jsonb:='[]'::jsonb; v_s jsonb; v_a jsonb;
begin
  v_doc:=public.analyze_text_structural_shadow_v12(p_text,p_release_code);
  for v_s in select x from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences}','[]'::jsonb)) x loop
    v_a:=public.apply_grammar_validation_v2(coalesce(v_s->'analysis','{}'::jsonb),p_release_code);
    v_sentences:=v_sentences||jsonb_build_array(jsonb_set(v_s,'{analysis}',v_a,true));
  end loop;
  return jsonb_set(v_doc,'{document_graph,sentences}',v_sentences,true);
end;
$function$
