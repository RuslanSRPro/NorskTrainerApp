-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_v27(p_text text, p_release_code text DEFAULT 'runtime-structural-v1.27'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare d jsonb; out_s jsonb; s jsonb; a jsonb; m jsonb;
begin
 d:=public.analyze_text_structural_shadow_v4(p_text,p_release_code);
 out_s:='[]'::jsonb;
 for s in select x from jsonb_array_elements(coalesce(d#>'{document_graph,sentences}','[]'::jsonb)) x loop
   a:=public.apply_morphological_rule_dispatcher_to_analysis_v1(coalesce(s->'analysis','{}'::jsonb),p_release_code);
   a:=public.apply_local_pos_disambiguation_v1(a);
   a:=public.apply_phrase_build_v1(a,p_release_code);
   a:=public.apply_structural_pos_refinement_v1(a,p_release_code);
   a:=public.apply_construction_recognition_v1(a,p_release_code);
   a:=public.apply_construction_resolution_v1(a,p_release_code);
   a:=public.apply_predicate_build_v1(a,p_release_code);
   a:=public.apply_clause_build_v1(a,p_release_code);
   a:=public.apply_dependency_build_v2(a,p_release_code);
   a:=public.apply_grammar_validation_v2(a,p_release_code);
   a:=public.apply_interpretation_v2(a,p_release_code);
   s:=jsonb_set(s,'{analysis}',a,true);
   m:=public.build_sentence_model_v2(s,p_release_code);
   a:=jsonb_set(a,'{language_graph,sentence_model_v2}',m,true);
   s:=jsonb_set(s,'{analysis}',a,true);
   out_s:=out_s||jsonb_build_array(s);
 end loop;
 d:=jsonb_set(d,'{document_graph,sentences}',out_s,true);
 d:=public.apply_pedagogical_projection_v1(d,p_release_code);
 d:=public.apply_rule_execution_pilot_v1(d,p_release_code);
 d:=public.apply_rule_execution_plane_v1(d,p_release_code);
 d:=public.apply_representative_rule_suite_v1(d,'representative-rule-suite-v1');
 d:=public.apply_compiler_execution_closure_v2(d,p_release_code);
 d:=public.apply_upstream_capability_closure_v1(d);
 d:=public.apply_subordinate_clause_foundation_v1(d);
 return d||jsonb_build_object('engine_version','grammar-structural-shadow-v27');
end;
$function$
