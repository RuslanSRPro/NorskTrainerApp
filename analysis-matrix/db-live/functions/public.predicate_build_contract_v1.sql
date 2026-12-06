-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.predicate_build_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object('version','predicate-build-v1','input_layers',jsonb_build_array('construction_resolution_v1','construction_recognition_v1','phrase_build_v1','structural_pos_v1','morphology_v1','legacy finite clause anchors'),
'authoritative_output','language_graph.predicate_build_v1.predicates','hypothesis_output','language_graph.predicate_build_v1.predicate_hypotheses','blocked_output','language_graph.predicate_build_v1.blocked_predicates',
'predicate_kinds',jsonb_build_array('simple_verbal','modal_compound','modal_chain','auxiliary_compound','copular','nonfinite_infinitive'),'finiteness',jsonb_build_array('finite','nonfinite'),
'head_model',jsonb_build_object('finite_token_index','finite grammatical member when present','grammatical_head_token_index','finite verbal head for finite predicates; lexical verb for nonfinite predicates','lexical_head_token_index','lexical main verb where construction evidence supplies one','predicative_complement_token_index','copular complement where present'),
'policy',jsonb_build_array('resolved Construction Resolution groups produce authoritative predicates','unresolved construction groups produce predicate hypotheses rather than authoritative predicates','blocked groups produce blocked_predicates and suppress false simple finite fallback on the same finite anchor','a finite clause anchor not covered by a construction group produces a simple_verbal predicate','marked infinitive constructions produce nonfinite predicate units independently of the matrix finite predicate','compatible construction components are folded into the selected composite predicate instead of becoming duplicate predicates','legacy language_graph clauses and phrase outputs are immutable compatibility inputs'),
'statuses',jsonb_build_array('resolved','hypothesis','blocked'),'non_goals',jsonb_build_array('subject attachment','argument structure','valency','semantic roles','clause rebuilding','passive recovery','ellipsis recovery','tense/aspect interpretation','modal scope'),
'architecture_closed_criterion','New known resolved construction families map to common predicate head/member roles without mutating Construction Resolution or legacy clause logic.');
$function$
