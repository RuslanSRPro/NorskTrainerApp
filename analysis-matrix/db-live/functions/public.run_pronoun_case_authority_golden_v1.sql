-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_baseline_release_code text
CREATE OR REPLACE FUNCTION public.run_pronoun_case_authority_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.38'::text, p_baseline_release_code text DEFAULT 'runtime-structural-v1.37'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  -- Only the keys listed in "target"/"baseline" are asserted; other observed facts are ignored.
  v_cases constant jsonb := $json$[
    {"sentence":"Meg ser han",
     "target":  {"clauses":1,"subject":3,"authority_status":"applied","authority_reason":null,"subject_of_sources":[3]},
     "baseline":{"clauses":0,"subject":null,"authority_status":"not_applied","authority_reason":"no_subject_evidence","subject_of_sources":[]}},
    {"sentence":"Jeg ser ham",
     "target":  {"clauses":1,"subject":1,"authority_status":"not_applied","authority_reason":"clauses_present","subject_of_sources":[1]},
     "baseline":{"clauses":1,"subject":1,"authority_status":"not_applied","authority_reason":"no_subject_evidence","subject_of_sources":[1]}},
    {"sentence":"Han ser meg",
     "target":  {"clauses":1,"subject":1,"authority_status":"not_applied","authority_reason":"clauses_present","subject_of_sources":[1]},
     "baseline":{"clauses":1,"subject":1,"authority_status":"not_applied","authority_reason":"no_subject_evidence","subject_of_sources":[1]}},
    {"sentence":"Katten sover",
     "target":  {"clauses":1,"authority_status":"not_applied","authority_reason":"no_subject_evidence"},
     "baseline":{"clauses":1,"authority_status":"not_applied","authority_reason":"no_subject_evidence"}},
    {"sentence":"Meg og han ser",
     "target":  {"clauses":1,"subject":3,"authority_status":"not_applied","authority_reason":"clauses_present"},
     "baseline":{"clauses":1,"subject":3,"authority_status":"not_applied","authority_reason":"no_subject_evidence"}},
    {"sentence":"Det er meg",
     "target":  {"clauses":0,"authority_status":"not_applied","authority_reason":"evidence_pattern_not_ovs","subject_of_sources":[]},
     "baseline":{"clauses":0,"authority_status":"not_applied","authority_reason":"no_subject_evidence","subject_of_sources":[]}},
    {"sentence": "Meg ser hun", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Ham ser jeg", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Henne ser jeg", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Dem ser vi", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Oss ser de", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Den ser jeg", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Det ser jeg", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Meg ser dere", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Dere ser meg", "target": {"clauses": 1, "subject": 1, "authority_status": "not_applied", "authority_reason": "clauses_present", "subject_of_sources": [1]}, "baseline": {"clauses": 1, "subject": 1, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": [1]}},
    {"sentence": "Jeg ser han", "target": {"clauses": 1, "subject": 1, "authority_status": "not_applied", "authority_reason": "clauses_present", "subject_of_sources": [1]}, "baseline": {"clauses": 1, "subject": 1, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": [1]}},
    {"sentence": "Han ser henne", "target": {"clauses": 1, "subject": 1, "authority_status": "not_applied", "authority_reason": "clauses_present", "subject_of_sources": [1]}, "baseline": {"clauses": 1, "subject": 1, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": [1]}},
    {"sentence": "Meg ser han ikke", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Ham kjenner jeg godt", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Henne liker vi ikke", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Meg har han sett", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Ham vil jeg ikke se", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": []}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}, "known_gap": true},
    {"sentence": "Dem kan vi hjelpe", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": []}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}, "known_gap": true},
    {"sentence": "I dag ser jeg ham", "target": {"clauses": 1, "subject": 4, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [4]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Nå hjelper hun meg", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "I går så vi dem", "target": {"clauses": 1, "subject": 4, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [4]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Det vet jeg ikke", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Den har jeg lest", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Ser du meg", "target": {"clauses": 1, "subject": 2, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [2]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}},
    {"sentence": "Hvem ser du", "target": {"clauses": 1, "subject": 3, "authority_status": "applied", "authority_reason": null, "subject_of_sources": [3]}, "baseline": {"clauses": 0, "subject": null, "authority_status": "not_applied", "authority_reason": "no_subject_evidence", "subject_of_sources": []}}
  ]$json$::jsonb;
  c jsonb; side text; v_rel text; v_exp jsonb; v_act jsonb; v_obs jsonb; v_toks jsonb;
  v_results jsonb := '[]'::jsonb; v_total int := 0; v_passed int := 0; v_ok boolean; v_md5 text;
begin
  if not exists (select 1 from public.grammar_runtime_releases where code = p_release_code) then
    raise exception 'R116: target release % not found', p_release_code; end if;
  if not exists (select 1 from public.grammar_runtime_releases where code = p_baseline_release_code) then
    raise exception 'R116: baseline release % not found', p_baseline_release_code; end if;

  for c in select x from jsonb_array_elements(v_cases) x loop
    select jsonb_agg(jsonb_build_object('legacy_index', w.ord, 'canonical_token_id', 'r116-'||w.ord,
             'surface', w.word, 'normalized_surface', lower(w.word), 'kind', 'word') order by w.ord)
      into v_toks
    from unnest(string_to_array(c->>'sentence', ' ')) with ordinality w(word, ord);

    foreach side in array array['target','baseline'] loop
      v_rel := case side when 'target' then p_release_code else p_baseline_release_code end;
      v_exp := c->side;
      v_obs := public.pronoun_golden_observe_v1(public.run_canonical_legacy_compatibility_v140(v_toks, v_rel));
      select jsonb_object_agg(k, v_obs->k) into v_act from jsonb_object_keys(v_exp) k;
      v_ok := (v_act = v_exp);
      v_total := v_total + 1; if v_ok then v_passed := v_passed + 1; end if;
      v_results := v_results || jsonb_build_array(jsonb_build_object(
        'check', case when c ? 'known_gap' then 'known_gap ' else '' end||side||': '||(c->>'sentence'), 'release', v_rel, 'passed', v_ok,
        'expected', v_exp, 'actual', v_act));
    end loop;
  end loop;

  -- self-test: the comparison must be able to FAIL (a deliberately wrong expectation must not match)
  v_obs := public.pronoun_golden_observe_v1(public.run_canonical_legacy_compatibility_v140(
             (select jsonb_agg(jsonb_build_object('legacy_index', w.ord, 'canonical_token_id', 'r134-st-'||w.ord,
                'surface', w.word, 'normalized_surface', lower(w.word), 'kind', 'word') order by w.ord)
                from unnest(string_to_array('Meg ser han',' ')) with ordinality w(word, ord)), p_release_code));
  select jsonb_object_agg(k, v_obs->k) into v_act from jsonb_object_keys('{"clauses":9}'::jsonb) k;
  v_ok := (v_act <> '{"clauses":9}'::jsonb);
  v_total := v_total + 1; if v_ok then v_passed := v_passed + 1; end if;
  v_results := v_results || jsonb_build_array(jsonb_build_object('check','self-test: wrong expectation is detected','passed',v_ok));

  -- invariant 1: V32 base structure untouched (md5 recorded in R097)
  v_md5 := md5(pg_get_functiondef('public.apply_v32_base_structure_from_tokens_v140(jsonb)'::regprocedure));
  v_ok := (v_md5 = '28301d551fa68a9cfe356d75ec35149f');
  v_total := v_total + 1; if v_ok then v_passed := v_passed + 1; end if;
  v_results := v_results || jsonb_build_array(jsonb_build_object('check','invariant: V32 definition md5','passed',v_ok,
    'expected','28301d551fa68a9cfe356d75ec35149f','actual',v_md5));

  -- invariant 2: RPC and the new functions are closed to clients
  v_ok := not (has_function_privilege('anon','public.run_canonical_legacy_compatibility_v140(jsonb,text)'::regprocedure,'execute')
            or has_function_privilege('authenticated','public.run_canonical_legacy_compatibility_v140(jsonb,text)'::regprocedure,'execute')
            or has_function_privilege('anon','public.apply_pronoun_subject_authority_v1(jsonb,text)'::regprocedure,'execute')
            or has_function_privilege('authenticated','public.apply_pronoun_subject_authority_v1(jsonb,text)'::regprocedure,'execute'));
  v_total := v_total + 1; if v_ok then v_passed := v_passed + 1; end if;
  v_results := v_results || jsonb_build_array(jsonb_build_object('check','invariant: RPC and authority closed to anon/authenticated','passed',v_ok));

  return jsonb_build_object('version','pronoun-case-authority-golden-v1','release_code',p_release_code,
    'baseline_release_code',p_baseline_release_code,'total',v_total,'passed',v_passed,'failed',v_total-v_passed,
    'ok',(v_total = v_passed), 'checks', v_results);
end;
$function$
