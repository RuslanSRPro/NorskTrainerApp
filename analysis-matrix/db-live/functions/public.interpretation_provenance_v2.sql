-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_family text
CREATE OR REPLACE FUNCTION public.interpretation_provenance_v2(p_release_code text, p_family text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_out jsonb:='[]'::jsonb; v_codes text[]; v_code text; v_s jsonb;
begin
  v_codes:=case p_family
    when 'finite_predication' then array['grammar.foundations.sentence.subject_predicate_core']
    when 'morphological_tense' then array['verb.tense.definition.finite_form_entailment','grammar.foundations.inflection.tense','verb.tense.forms.simple_inventory','verb.tense.forms.morphological_opposition_carrier']
    when 'perfect_tense_form' then array['verb.tense.forms.perfect_system','verb.tense.forms.finite_auxiliary_opposition','verb.tense.forms.present_perfect','verb.tense.forms.preterite_perfect','verb.temporal_reference.punctual_terminative.perfect_system_before_relation']
    when 'modal_structure' then array['verb.modal_auxiliary.bare_infinitive','verb.modal_auxiliary.chain','verb.modal_auxiliary.chain.finiteness','verb.modal_auxiliary.chain.scope_order','verb.modal_constructions.modal_meaning_depends_on_sentence_type','verb.modal_constructions.modal_meaning_depends_on_tense']
    when 'copular_predication' then array['grammar.foundations.phrase.copula_predicative_link','sentence.predicative.subject.copula.core_verbal_requirement','sentence.predicative.subject.copula.constituent_type_eligibility']
    when 'nonfinite_infinitive_profile' then array['verb.infinitive.semantic_definition','grammar.foundations.sentence.infinitive_construction_definition','sentence.subordinate.explicative.nominal.infinitive.reference.infinitive_verbal_no_subject','sentence.subordinate.explicative.nominal.infinitive.subject.reference.unexpressed_but_interpreted_subject','sentence.subordinate.explicative.nominal.infinitive.subject.reference.controller_depends_on_function']
    else array[]::text[] end;
  foreach v_code in array v_codes loop
    v_s:=public.interpretation_source_v2(p_release_code,v_code);
    if v_s is not null and v_s<>'{}'::jsonb then v_out:=v_out||jsonb_build_array(v_s); end if;
  end loop;
  return v_out;
end;
$function$
