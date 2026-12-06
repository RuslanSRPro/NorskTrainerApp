-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_v15(p_text text, p_release_code text DEFAULT 'runtime-structural-v1.15'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare d jsonb; out_s jsonb:='[]'::jsonb; s jsonb; a jsonb; m jsonb;
begin
  d:=public.analyze_text_structural_shadow_v14(p_text,p_release_code);
  for s in select x from jsonb_array_elements(coalesce(d#>'{document_graph,sentences}','[]'::jsonb)) x loop
    a:=coalesce(s->'analysis','{}'::jsonb);
    m:=public.build_sentence_model_v2(s,p_release_code);
    a:=jsonb_set(a,'{language_graph,sentence_model_v2}',m,true);
    out_s:=out_s||jsonb_build_array(jsonb_set(s,'{analysis}',a,true));
  end loop;
  return jsonb_set(d,'{document_graph,sentences}',out_s,true);
end;
$function$
