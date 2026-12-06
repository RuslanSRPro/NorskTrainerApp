-- live definition (pg_get_functiondef), overloads: 1

-- args: p_doc jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_subordinate_construction_recognition_v1(p_doc jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_sents jsonb:='[]'::jsonb; s jsonb; a jsonb; g jsonb; layer jsonb;
begin
  for s in select x from jsonb_array_elements(coalesce(p_doc#>'{document_graph,sentences}','[]'::jsonb)) x loop
    a:=coalesce(s->'analysis','{}'::jsonb);
    g:=coalesce(a->'language_graph','{}'::jsonb);
    layer:=public.build_subordinate_construction_recognition_v1(a,p_release_code);
    g:=jsonb_set(g,'{subordinate_construction_recognition_v1}',layer,true);
    a:=jsonb_set(a,'{language_graph}',g,true);
    s:=jsonb_set(s,'{analysis}',a,true);
    v_sents:=v_sents||jsonb_build_array(s);
  end loop;
  return jsonb_set(p_doc,'{document_graph,sentences}',v_sents,true);
end;
$function$
