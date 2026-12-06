-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_pronoun_subject_evidence_v1(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_tokens jsonb := coalesce(p_analysis#>'{language_graph,tokens}', '[]'::jsonb);
  v_ev     jsonb := coalesce(p_analysis#>'{language_graph,pronoun_case_evidence_v1,tokens}', '[]'::jsonb);
  v_items  jsonb := '[]'::jsonb;
  it jsonb; v_idx int; v_case text; v_lemma text; v_prev text; v_next text; v_guards jsonb; v_role text; v_strength text;
begin
  for it in select value from jsonb_array_elements(v_ev) order by (value->>'token_index')::int loop
    v_idx := (it->>'token_index')::int;
    select e->>'case', e->>'lemma' into v_case, v_lemma
      from jsonb_array_elements(it->'evidence') e
      where e->>'case' in ('nominative','accusative') order by e->>'case' limit 1;

    select lower(t->>'surface') into v_prev from jsonb_array_elements(v_tokens) t where (t->>'token_index')::int = v_idx - 1 limit 1;
    select lower(t->>'surface') into v_next from jsonb_array_elements(v_tokens) t where (t->>'token_index')::int = v_idx + 1 limit 1;

    v_guards := '[]'::jsonb;
    if v_case is not null then
      if v_prev in ('og','eller') or v_next in ('og','eller') then v_guards := v_guards || '"coordination"'::jsonb; end if;
      if v_prev in ('enn','som') then v_guards := v_guards || '"enn_som"'::jsonb; end if;
      if v_prev in ('for','uten','unntatt') then v_guards := v_guards || '"preposition_for_uten_unntatt"'::jsonb; end if;
      if v_prev in ('er','var','ble','blir','vaert','vært','blitt','være') then v_guards := v_guards || '"subject_predicative"'::jsonb; end if;
    end if;

    v_role := case v_case when 'nominative' then 'supports_subject'
                          when 'accusative' then 'opposes_subject'
                          else 'case_neutral' end;
    v_strength := case when v_case is null then 'none'
                       when jsonb_array_length(v_guards) > 0 then 'weakened' else 'default' end;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'token_index', v_idx, 'surface', it->>'surface', 'lemma', v_lemma, 'case', v_case,
      'subject_evidence', v_role, 'strength', v_strength, 'guards', v_guards));
  end loop;

  return jsonb_set(p_analysis, '{language_graph,pronoun_subject_evidence_v1}', jsonb_build_object(
    'version', 'pronoun-subject-evidence-v1',
    'release_code', p_release_code,
    'status', case when jsonb_array_length(v_items) = 0 then 'no_evidence' else 'evidence_attached' end,
    'soft_evidence_only', true,
    'decides_clause', false,
    'not_modelled', jsonb_build_array('detached_forms_not_detectable_from_tokens', 'hun_as_object'),
    'tokens', v_items), true);
end;
$function$
