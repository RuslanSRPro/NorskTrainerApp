-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_subordinate_construction_recognition_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.34'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  tests jsonb:='[]'::jsonb;
  d jsonb; l jsonb; b jsonb; hot jsonb; inh jsonb; factinh jsonb; forms jsonb; sm jsonb; ped jsonb;
  n int; total int; passed int; failed int;
begin
  d:=public.analyze_text_structural_shadow_v34('Han sier at han ikke kommer.',p_release_code); l:=d#>'{document_graph,sentences,0,analysis,language_graph,subordinate_construction_recognition_v1}';
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('at.resolved_count',(l#>>'{summary,resolved_construction_count}')::int=1,jsonb_build_object('actual',l#>'{summary,resolved_construction_count}','expected',1)));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('at.family',l#>>'{constructions,0,construction_family}'='nominal_at_clause',jsonb_build_object('actual',l#>>'{constructions,0,construction_family}','expected','nominal_at_clause')));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('at.marker_relation',l#>>'{marker_relations,0,relation}'='mark',jsonb_build_object('actual',l#>>'{marker_relations,0,relation}','expected','mark')));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('at.marker_to_finite',(l#>>'{marker_relations,0,clause_head_token_index}')::int=6,jsonb_build_object('actual',l#>'{marker_relations,0,clause_head_token_index}','expected',6)));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('at.attachment_unresolved',l#>>'{constructions,0,attachment_status}'='unresolved',jsonb_build_object('actual',l#>>'{constructions,0,attachment_status}')));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('at.function_unresolved',l#>>'{constructions,0,syntactic_function}'='unresolved',jsonb_build_object('actual',l#>>'{constructions,0,syntactic_function}')));

  d:=public.analyze_text_structural_shadow_v34('Han dro for at han skulle hjelpe.',p_release_code); l:=d#>'{document_graph,sentences,0,analysis,language_graph,subordinate_construction_recognition_v1}';
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('for_at.hypothesis_count',(l#>>'{summary,hypothesis_count}')::int=1,l->'summary'));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('for_at.family',l#>>'{construction_hypotheses,0,construction_family}'='for_at_compound_subjunction_candidate',jsonb_build_object('actual',l#>>'{construction_hypotheses,0,construction_family}')));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('for_at.not_resolved',(l#>>'{summary,resolved_construction_count}')::int=0,l->'summary'));

  d:=public.analyze_text_structural_shadow_v34('Det skjedde slik at alle forstod.',p_release_code); l:=d#>'{document_graph,sentences,0,analysis,language_graph,subordinate_construction_recognition_v1}';
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('slik_at.hypothesis_count',(l#>>'{summary,hypothesis_count}')::int=1,l->'summary'));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('slik_at.family',l#>>'{construction_hypotheses,0,construction_family}'='slik_at_compound_subjunction_candidate',jsonb_build_object('actual',l#>>'{construction_hypotheses,0,construction_family}')));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('slik_at.not_resolved',(l#>>'{summary,resolved_construction_count}')::int=0,l->'summary'));

  d:=public.analyze_text_structural_shadow_v34('fordi han ikke reiser.',p_release_code); l:=d#>'{document_graph,sentences,0,analysis,language_graph,subordinate_construction_recognition_v1}';
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('fordi.foundation_resolved',(l#>>'{summary,resolved_construction_count}')::int=1,l->'summary'));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('fordi.family',l#>>'{constructions,0,construction_family}'='fordi_introduced_adverbial_clause',jsonb_build_object('actual',l#>>'{constructions,0,construction_family}')));

  d:=public.analyze_text_structural_shadow_v34('Han gikk fordi han var trøtt.',p_release_code); l:=d#>'{document_graph,sentences,0,analysis,language_graph,subordinate_construction_recognition_v1}';
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('embedded_fordi.conservative_hypothesis',(l#>>'{summary,hypothesis_count}')::int=1,l->'summary'));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('embedded_fordi.no_false_resolution',(l#>>'{summary,resolved_construction_count}')::int=0,l->'summary'));

  d:=public.analyze_text_structural_shadow_v34('Han reiser ikke.',p_release_code); l:=d#>'{document_graph,sentences,0,analysis,language_graph,subordinate_construction_recognition_v1}';
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('main.no_construction',(l#>>'{summary,resolved_construction_count}')::int=0 and (l#>>'{summary,hypothesis_count}')::int=0,l->'summary'));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('no_learner_error_claims',(l#>>'{summary,learner_error_claims}')::int=0,l->'summary'));

  hot:=public.runtime_hot_path_isolation_audit_v1('analyze_text_structural_shadow_v34');
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('architecture.hot_path_isolated',(hot->>'pass')::boolean,hot));
  inh:=public.validate_runtime_child_release_inheritance_v1(p_release_code);
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('architecture.rule_inheritance',(inh->>'valid')::boolean,inh));
  factinh:=public.validate_runtime_materialized_fact_inheritance_v1(p_release_code);
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('architecture.runtime_fact_inheritance',(factinh->>'valid')::boolean,factinh));
  select count(*)::int into n from public.grammar_rules where code like 'nrg_rt_v1.%' and is_active;
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('architecture.global_nrg_active_zero',n=0,jsonb_build_object('active_nrg',n)));
  select count(*)::int into n
  from public.grammar_runtime_release_rules rr join public.grammar_runtime_releases cr on cr.id=rr.release_id
  where cr.code=p_release_code and not exists(
    select 1 from public.grammar_runtime_release_rules prr join public.grammar_runtime_releases pr on pr.id=prr.release_id
    where pr.code='runtime-structural-v1.33' and prr.rule_id=rr.rule_id
  );
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('architecture.child_only_rules_zero',n=0,jsonb_build_object('child_only_rules',n)));

  b:=public.plan_scoped_manifest_batch_dry_run_v2('word_order.subordinate_schema_b_core.v1',p_release_code);
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('applicability.schema_b_batch_still_blocked',b->>'batch_state'='blocked_applicability',b));
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('applicability.zero_materialization_allowed',(b->>'materialization_allowed_count')::int=0,b));

  forms:=public.run_forms_tenses_degrees_golden_v1(p_release_code);
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('regression.forms_tenses_degrees',(forms->>'failed')::int=0,forms));
  sm:=public.run_sentence_model_golden_v2(p_release_code);
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('regression.sentence_model',(sm->>'failed')::int=0,sm));
  ped:=public.run_pedagogical_projection_golden_v1(p_release_code);
  tests:=tests||jsonb_build_array(public.golden_assertion_v1('regression.pedagogy',(ped->>'failed')::int=0,ped));

  total:=jsonb_array_length(tests);
  select count(*)::int into passed from jsonb_array_elements(tests) x where (x->>'passed')::boolean;
  failed:=total-passed;
  return jsonb_build_object('version','subordinate-construction-recognition-golden-v1','release_code',p_release_code,'total',total,'passed',passed,'failed',failed,'failures',(select coalesce(jsonb_agg(x),'[]'::jsonb) from jsonb_array_elements(tests) x where not (x->>'passed')::boolean),'tests',tests);
end;
$function$
