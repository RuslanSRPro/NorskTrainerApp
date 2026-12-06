-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.runtime_release_baseline_parity_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare c record; pp jsonb; cmp jsonb; parity int := 0; total int := 0; diff jsonb := '[]'::jsonb;
begin
  for c in select cmpr.case_code, cmpr.input_text, cmpr.shadow_projection sept1
             from public.grammar_shadow_v2_comparisons cmpr
            where cmpr.batch_id = '90e7c9c2-62ee-4ff1-8686-b89d4c3df72b' and cmpr.execution_status = 'completed'
            order by cmpr.case_code loop
    pp := public.project_structural_grammar_shadow_v2(coalesce(
            public.analyze_text_structural_shadow_v37(c.input_text, 'runtime-structural-v1.37')#>'{document_graph,sentences,0,analysis}', '{}'));
    cmp := public.compare_grammar_shadow_v2(c.sept1, pp);
    total := total + 1;
    if cmp->>'classification' = 'parity' then parity := parity + 1;
    else diff := diff || jsonb_build_array(jsonb_build_object('case', c.case_code, 'classification', cmp->>'classification'));
    end if;
  end loop;
  return jsonb_build_object('ok', total = 34 and parity = 34, 'parity', parity, 'total', total,
                            'reference_batch', '90e7c9c2', 'diff', diff);
end $function$
