-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_family text
CREATE OR REPLACE FUNCTION public.grammar_validation_provenance_v2(p_release_code text, p_family text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_out jsonb:='[]'::jsonb; v_codes text[]; v_code text; v_s jsonb;
begin
  v_codes:=case p_family
    when 'clause_predicate_integrity' then array['grammar.foundations.sentence.subject_predicate_core','grammar.foundations.sentence.finite_predicate']
    when 'finite_subject_integrity' then array['grammar.foundations.sentence.subject_predicate_core','sentence.subject.definition.nominal_finite_predicate']
    when 'finite_head_integrity' then array['grammar.foundations.sentence.finite_predicate']
    when 'modal_governance' then array['grammar.foundations.phrase.auxiliary_chain_finiteness','verb.modal_auxiliary.chain','verb.modal_auxiliary.chain.finiteness']
    when 'auxiliary_governance' then array['verb.compound_form.finite_aux_nonfinite_main','verb.auxiliary.complement.nonfinite_main']
    when 'copular_link' then array['grammar.foundations.phrase.copula_predicative_link']
    when 'nonfinite_infinitive_shape' then array['grammar.foundations.sentence.infinitive_construction_definition','verb.infinitive.construction_head','verb.infinitive.marker.aa','sentence.subordinate.explicative.nominal.infinitive.reference.infinitive_verbal_no_subject']
    else array[]::text[] end;
  foreach v_code in array v_codes loop
    v_s:=public.grammar_validation_source_v2(p_release_code,v_code);
    if v_s is not null and v_s<>'{}'::jsonb then v_out:=v_out||jsonb_build_array(v_s); end if;
  end loop;
  return v_out;
end;
$function$
