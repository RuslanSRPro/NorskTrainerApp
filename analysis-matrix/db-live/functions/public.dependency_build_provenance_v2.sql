-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_relation text
CREATE OR REPLACE FUNCTION public.dependency_build_provenance_v2(p_release_code text, p_relation text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_out jsonb:='[]'::jsonb; v_codes text[]; v_code text; v_s jsonb;
begin
  v_codes:=case p_relation
    when 'subject_of' then array['grammar.foundations.sentence.subject_predicate_core','sentence.subject.definition.nominal_finite_predicate']
    when 'predicate_of_clause' then array['verb.phrase.predicate','grammar.foundations.sentence.subject_predicate_core']
    when 'grammatical_head_of_predicate' then array['verb.form.finite.predicate_head']
    when 'finite_member_of_predicate' then array['verb.form.finite.predicate_head']
    when 'lexical_head_of_predicate' then array['verb.compound_form.finite_aux_nonfinite_main','verb.auxiliary.complement.nonfinite_main']
    when 'modal_governs' then array['verb.modal_auxiliary.chain','verb.modal_auxiliary.chain.finiteness']
    when 'auxiliary_governs' then array['verb.compound_form.finite_aux_nonfinite_main','verb.auxiliary.complement.nonfinite_main']
    when 'copula_links_predicative' then array['grammar.foundations.phrase.copula_predicative_link']
    when 'infinitive_marker_of_predicate' then array['verb.infinitive.marker.aa','verb.infinitive.construction_head']
    else array[]::text[] end;
  foreach v_code in array v_codes loop
    v_s:=public.dependency_build_source_v2(p_release_code,v_code);
    if v_s is not null and v_s<>'{}'::jsonb then v_out:=v_out||jsonb_build_array(v_s); end if;
  end loop;
  return v_out;
end;
$function$
