-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_clause_type text
CREATE OR REPLACE FUNCTION public.clause_build_provenance_v1(p_release_code text, p_clause_type text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_out jsonb:='[]'::jsonb; v_s jsonb;
begin
  if p_clause_type='finite' then
    foreach v_s in array array[public.clause_build_source_v1(p_release_code,'grammar.foundations.sentence.subject_predicate_core'),public.clause_build_source_v1(p_release_code,'grammar.foundations.sentence.finite_predicate'),public.clause_build_source_v1(p_release_code,'sentence.subject.definition.nominal_finite_predicate')] loop
      if v_s is not null and v_s<>'{}'::jsonb then v_out:=v_out||jsonb_build_array(v_s); end if;
    end loop;
  elsif p_clause_type='nonfinite' then
    foreach v_s in array array[public.clause_build_source_v1(p_release_code,'verb.infinitive.construction_head'),public.clause_build_source_v1(p_release_code,'sentence.subordinate.explicative.nominal.infinitive.reference.function_parallel_at_clause'),public.clause_build_source_v1(p_release_code,'sentence.subordinate.explicative.nominal.infinitive.reference.derived_from_at_clause_analysis')] loop
      if v_s is not null and v_s<>'{}'::jsonb then v_out:=v_out||jsonb_build_array(v_s); end if;
    end loop;
  end if;
  return v_out;
end;
$function$
