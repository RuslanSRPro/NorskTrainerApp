-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_v10(p_text text, p_release_code text DEFAULT 'runtime-structural-v1.10'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_doc jsonb; v_sentences jsonb:='[]'::jsonb; v_s jsonb; v_analysis jsonb;
begin
  v_doc:=public.analyze_text_structural_shadow_v9(p_text,p_release_code);
  for v_s in select s from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences}','[]'::jsonb)) s loop
    v_analysis:=public.apply_predicate_build_v1(v_s->'analysis',p_release_code);
    v_sentences:=v_sentences||jsonb_build_array(jsonb_set(v_s,'{analysis}',v_analysis,true));
  end loop;
  v_doc:=jsonb_set(v_doc,'{document_graph,sentences}',v_sentences,true);
  return v_doc||jsonb_build_object('engine_version','grammar-structural-shadow-v10','predicate_build',jsonb_build_object('contract','predicate-build-v1','authoritative_output','document_graph.sentences[].analysis.language_graph.predicate_build_v1.predicates','hypothesis_output','document_graph.sentences[].analysis.language_graph.predicate_build_v1.predicate_hypotheses'));
end;
$function$
