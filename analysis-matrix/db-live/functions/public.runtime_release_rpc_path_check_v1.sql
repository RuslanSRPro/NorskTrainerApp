-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.runtime_release_rpc_path_check_v1(p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare s record; r jsonb; n_out int; ok boolean := true; res jsonb := '[]'::jsonb;
begin
  for s in select * from (values
    ('Jeg sover', '[{"legacy_index":1,"canonical_token_id":"g0","surface":"Jeg","normalized_surface":"jeg","kind":"word"},
                    {"legacy_index":2,"canonical_token_id":"g1","surface":"sover","normalized_surface":"sover","kind":"word"}]'::jsonb),
    ('Meg ser han', '[{"legacy_index":1,"canonical_token_id":"g0","surface":"Meg","normalized_surface":"meg","kind":"word"},
                      {"legacy_index":2,"canonical_token_id":"g1","surface":"ser","normalized_surface":"ser","kind":"word"},
                      {"legacy_index":3,"canonical_token_id":"g2","surface":"han","normalized_surface":"han","kind":"word"}]'::jsonb),
    ('I dag leser hun boka', '[{"legacy_index":1,"canonical_token_id":"g0","surface":"I","normalized_surface":"i","kind":"word"},
                               {"legacy_index":2,"canonical_token_id":"g1","surface":"dag","normalized_surface":"dag","kind":"word"},
                               {"legacy_index":3,"canonical_token_id":"g2","surface":"leser","normalized_surface":"leser","kind":"word"},
                               {"legacy_index":4,"canonical_token_id":"g3","surface":"hun","normalized_surface":"hun","kind":"word"},
                               {"legacy_index":5,"canonical_token_id":"g4","surface":"boka","normalized_surface":"boka","kind":"word"}]'::jsonb)
  ) v(txt, toks) loop
    begin
      r := public.run_canonical_legacy_compatibility_v140(s.toks, p_release_code);
      n_out := case when jsonb_typeof(r#>'{language_graph,tokens}') = 'array'
                    then jsonb_array_length(r#>'{language_graph,tokens}') else 0 end;
      if n_out <> jsonb_array_length(s.toks) then ok := false; end if;
      res := res || jsonb_build_array(jsonb_build_object('text', s.txt, 'tokens_in', jsonb_array_length(s.toks),
               'tokens_out', n_out,
               'subject_authority', r#>>'{language_graph,pronoun_subject_authority_v1,status}',
               'subject_token_index', r#>'{language_graph,pronoun_subject_authority_v1,subject_token_index}'));
    exception when others then
      ok := false;
      res := res || jsonb_build_array(jsonb_build_object('text', s.txt, 'error', left(sqlerrm, 200)));
    end;
  end loop;
  return jsonb_build_object('ok', ok, 'release_code', p_release_code, 'cases', res);
end $function$
