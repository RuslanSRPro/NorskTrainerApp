-- live definition (pg_get_functiondef), overloads: 1

-- args: p_doc jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_pedagogical_projection_v1(p_doc jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_sentences jsonb := '[]'::jsonb;
  v_sentence jsonb;
  v_projected jsonb;
begin
  for v_sentence in select value from jsonb_array_elements(coalesce(p_doc#>'{document_graph,sentences}','[]'::jsonb))
  loop
    v_projected := public.build_pedagogical_projection_v1(v_sentence,p_release_code);
    v_sentence := jsonb_set(v_sentence,'{analysis,language_graph,pedagogical_projection_v1}',v_projected,true);
    v_sentences := v_sentences || jsonb_build_array(v_sentence);
  end loop;
  return jsonb_set(p_doc,'{document_graph,sentences}',v_sentences,true);
end;
$function$
