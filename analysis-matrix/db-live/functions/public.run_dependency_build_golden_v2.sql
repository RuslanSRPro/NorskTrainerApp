-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_dependency_build_golden_v2(p_release_code text DEFAULT 'runtime-structural-v1.12'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_status text; v_batch uuid:=gen_random_uuid(); t record; v_doc jsonb; v_parent_doc jsonb; v_layer jsonb; v_actual jsonb; v_pass boolean; v_count int:=0;
  v_kind text; v_rel text; v_source text; v_candidate text;
begin
  select id,status into v_release_id,v_status from public.grammar_runtime_releases where code=p_release_code for update;
  if v_release_id is null then raise exception 'Release not found'; end if;
  if v_status not in ('build','golden') then raise exception 'Dependency Build Golden accepts build/golden, got %',v_status; end if;
  for t in select * from public.grammar_golden_tests where code like 'gt.dependency_build_v2.%' and status<>'disabled' order by code loop
    v_count:=v_count+1; v_kind:=t.input_fixture->>'kind'; v_rel:=t.input_fixture->>'relation'; v_source:=t.input_fixture->>'source'; v_candidate:=t.input_fixture->>'candidate_code';
    v_doc:=public.analyze_text_structural_shadow_v12(t.sentence,p_release_code);
    v_layer:=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,dependency_build_v2}','{}'::jsonb);
    if v_kind='edge' then
      select x into v_actual from jsonb_array_elements(coalesce(v_layer->'dependencies','[]'::jsonb)) x where x->>'relation'=v_rel limit 1;
    elsif v_kind='edge_surface' then
      select x into v_actual from jsonb_array_elements(coalesce(v_layer->'dependencies','[]'::jsonb)) x where x->>'relation'=v_rel and x->>'source_surface'=v_source limit 1;
    elsif v_kind='relation_count' then
      v_actual:=jsonb_build_object('count',(select count(*) from jsonb_array_elements(coalesce(v_layer->'dependencies','[]'::jsonb)) x where x->>'relation'=v_rel));
    elsif v_kind='dependency_count' then
      v_actual:=jsonb_build_object('count',jsonb_array_length(coalesce(v_layer->'dependencies','[]'::jsonb)));
    elsif v_kind='surface_edge_count' then
      v_actual:=jsonb_build_object('count',(select count(*) from jsonb_array_elements(coalesce(v_layer->'dependencies','[]'::jsonb)) x where x->>'source_surface'=t.input_fixture->>'surface' or x->>'target_surface'=t.input_fixture->>'surface'));
    elsif v_kind='hypothesis' then
      select x into v_actual from jsonb_array_elements(coalesce(v_layer->'dependency_hypotheses','[]'::jsonb)) x limit 1;
    elsif v_kind='blocked' then
      select x into v_actual from jsonb_array_elements(coalesce(v_layer->'blocked_dependencies','[]'::jsonb)) x limit 1;
    elsif v_kind='provenance' then
      select jsonb_build_object('has_source',exists(select 1 from jsonb_array_elements(coalesce(x->'provenance','[]'::jsonb)) p where p->>'candidate_code'=v_candidate)) into v_actual from jsonb_array_elements(coalesce(v_layer->'dependencies','[]'::jsonb)) x where x->>'relation'=v_rel limit 1;
    elsif v_kind='provenance_surface' then
      select jsonb_build_object('has_source',exists(select 1 from jsonb_array_elements(coalesce(x->'provenance','[]'::jsonb)) p where p->>'candidate_code'=v_candidate)) into v_actual from jsonb_array_elements(coalesce(v_layer->'dependencies','[]'::jsonb)) x where x->>'relation'=v_rel and x->>'source_surface'=v_source limit 1;
    elsif v_kind='legacy_parity' then
      v_parent_doc:=public.analyze_text_structural_shadow_v11(t.sentence,'runtime-structural-v1.11');
      v_actual:=jsonb_build_object('equal',coalesce(v_parent_doc#>'{document_graph,sentences,0,analysis,language_graph,dependencies}','[]'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,dependencies}','[]'::jsonb));
    else v_actual:='{}'::jsonb; end if;
    v_pass:=coalesce(v_actual,'{}'::jsonb) @> coalesce(t.expected_language_graph,'{}'::jsonb);
    insert into public.grammar_golden_test_runs(golden_test_id,runtime_release_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
    values(t.id,v_release_id,'dependency-build-golden-v2','grammar-structural-shadow-v12',v_pass,t.input_fixture,coalesce(v_actual,'{}'::jsonb),case when v_pass then '{}'::jsonb else jsonb_build_object('expected',t.expected_language_graph,'actual',v_actual) end,0,clock_timestamp(),clock_timestamp(),v_batch);
    update public.grammar_golden_tests set last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','dependency-build-golden-v2'),last_run_at=clock_timestamp(),updated_at=clock_timestamp() where id=t.id;
  end loop;
  if v_count<>24 then raise exception 'Dependency Build V2 Golden expected 24 tests, got %',v_count; end if;
  return v_batch;
end;
$function$
