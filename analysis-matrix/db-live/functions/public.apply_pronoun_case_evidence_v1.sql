-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_pronoun_case_evidence_v1(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_items jsonb := '[]'::jsonb;
  v_t jsonb; v_ev jsonb;
begin
  for v_t in
    select value from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb))
    order by nullif(value->>'token_index','')::int
  loop
    v_ev := public.pronoun_case_evidence_v2(lower(coalesce(v_t->>'surface','')), p_release_code);
    if jsonb_array_length(v_ev) > 0 then
      v_items := v_items || jsonb_build_array(jsonb_build_object(
        'token_index', (v_t->>'token_index')::int, 'surface', v_t->>'surface', 'evidence', v_ev));
    end if;
  end loop;
  return jsonb_set(p_analysis, '{language_graph,pronoun_case_evidence_v1}',
    jsonb_build_object(
      'version', 'pronoun-case-evidence-v1',
      'release_code', p_release_code,
      'status', case when jsonb_array_length(v_items) = 0 then 'no_evidence' else 'evidence_attached' end,
      'soft_evidence_only', true,
      'decides_clause', false,
      'tokens', v_items), true);
end;
$function$
