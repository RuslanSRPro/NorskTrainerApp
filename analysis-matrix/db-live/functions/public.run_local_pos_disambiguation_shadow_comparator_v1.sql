-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_parent_release_code text, p_corpus_version text
CREATE OR REPLACE FUNCTION public.run_local_pos_disambiguation_shadow_comparator_v1(p_release_code text DEFAULT 'runtime-structural-v1.5'::text, p_parent_release_code text DEFAULT 'runtime-structural-v1.4'::text, p_corpus_version text DEFAULT 'shadow-corpus-v2.0'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_child_id uuid;
  v_child_status text;
  v_parent_status text;
  v_expected integer;
  v_batch uuid;
  c record;
  v_parent_doc jsonb;
  v_child_doc jsonb;
  v_parent jsonb;
  v_child jsonb;
  v_bp jsonb;
  v_sp jsonb;
  v_cmp jsonb;
begin
  select id,status into v_child_id,v_child_status
  from public.grammar_runtime_releases where code=p_release_code;
  if v_child_id is null then raise exception 'Child release % not found',p_release_code; end if;
  if v_child_status not in ('golden','shadow') then raise exception 'Child must be golden/shadow, got %',v_child_status; end if;

  select status into v_parent_status
  from public.grammar_runtime_releases where code=p_parent_release_code;
  if v_parent_status<>'shadow' then raise exception 'Parent % must be shadow, got %',p_parent_release_code,v_parent_status; end if;

  select count(*)::int into v_expected
  from public.grammar_shadow_v2_corpus_cases
  where corpus_version=p_corpus_version and is_active;
  if v_expected<>34 then raise exception 'Local POS comparator expects 34 active cases, got %',v_expected; end if;

  insert into public.grammar_shadow_v2_batches(
    runtime_release_id,corpus_version,baseline_name,baseline_version,shadow_engine_version,
    active_legacy_rule_checksum,status,expected_cases,metadata,started_at
  ) values(
    v_child_id,p_corpus_version,p_parent_release_code,'grammar-structural-shadow-v4','grammar-structural-shadow-v5',
    public.grammar_shadow_v2_legacy_rule_checksum(),'running',v_expected,
    jsonb_build_object(
      'comparison_contract','grammar-shadow-comparison-v2.2',
      'evaluation_contract','grammar-shadow-comparator-v2.2',
      'comparison_mode','parent_child_local_pos_disambiguation_causal',
      'parent_release',p_parent_release_code,
      'child_release',p_release_code,
      'single_capability','Local POS Disambiguation V1',
      'child_projection','document_graph.sentences[0].analysis; local_pos_v1 excluded from common semantic projection',
      'legacy_is_oracle',false
    ),clock_timestamp()
  ) returning id into v_batch;

  for c in
    select id,code,input_text
    from public.grammar_shadow_v2_corpus_cases
    where corpus_version=p_corpus_version and is_active
    order by code
  loop
    begin
      v_parent_doc := public.analyze_text_structural_shadow_v4(c.input_text,p_parent_release_code);
      v_child_doc := public.analyze_text_structural_shadow_v5(c.input_text,p_release_code);
      v_parent := coalesce(v_parent_doc#>'{document_graph,sentences,0,analysis}','{}'::jsonb);
      v_child := coalesce(v_child_doc#>'{document_graph,sentences,0,analysis}','{}'::jsonb);
      v_bp := public.project_structural_grammar_shadow_v2(v_parent);
      v_sp := public.project_structural_grammar_shadow_v2(v_child);
      v_cmp := public.compare_grammar_shadow_v2(v_bp,v_sp);

      insert into public.grammar_shadow_v2_comparisons(
        batch_id,case_id,case_code,input_text,execution_status,classification,labels,
        baseline_result,shadow_result,baseline_projection,shadow_projection,comparison,
        baseline_duration_ms,shadow_duration_ms,baseline_version,shadow_version,error_message
      ) values(
        v_batch,c.id,c.code,c.input_text,'completed',v_cmp->>'classification',coalesce(v_cmp->'labels','[]'::jsonb),
        v_parent,v_child,v_bp,v_sp,v_cmp,null,null,
        'grammar-structural-shadow-v4','grammar-structural-shadow-v5',null
      );
    exception when others then
      insert into public.grammar_shadow_v2_comparisons(
        batch_id,case_id,case_code,input_text,execution_status,classification,labels,
        baseline_result,shadow_result,baseline_projection,shadow_projection,comparison,
        baseline_version,shadow_version,error_message
      ) values(
        v_batch,c.id,c.code,c.input_text,'error',null,'[]'::jsonb,
        '{}'::jsonb,'{}'::jsonb,'{}'::jsonb,'{}'::jsonb,'{}'::jsonb,
        'grammar-structural-shadow-v4','grammar-structural-shadow-v5',sqlerrm
      );
    end;
  end loop;

  perform public.finalize_grammar_shadow_v2_batch(v_batch);
  return v_batch;
end;
$function$
