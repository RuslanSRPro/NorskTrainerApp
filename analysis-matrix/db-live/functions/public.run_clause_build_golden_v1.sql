-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_clause_build_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.11'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_status text; v_batch uuid:=gen_random_uuid(); t record; v_doc jsonb; v_parent_doc jsonb; v_layer jsonb; v_actual jsonb; v_pass boolean; v_count int:=0;
  v_kind text; v_clause_type text; v_bucket text; v_candidate_code text;
begin
  select r.id,r.status into v_release_id,v_status from public.grammar_runtime_releases r where r.code=p_release_code for update;
  if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
  if v_status not in ('build','golden') then raise exception 'Clause Build Golden accepts build/golden, got %',v_status; end if;
  for t in select * from public.grammar_golden_tests where code like 'gt.clause_build_v1.%' and status<>'disabled' order by code loop
    v_count:=v_count+1; v_kind:=t.input_fixture->>'kind'; v_clause_type:=t.input_fixture->>'clause_type'; v_bucket:=t.input_fixture->>'bucket';
    v_doc:=public.analyze_text_structural_shadow_v11(t.sentence,p_release_code);
    v_layer:=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,clause_build_v1}','{}'::jsonb);
    if v_kind='clause' then select x into v_actual from jsonb_array_elements(coalesce(v_layer->'clauses','[]'::jsonb)) x where (v_clause_type is null or x->>'clause_type'=v_clause_type) order by x->>'id' limit 1;
    elsif v_kind='hypothesis' then select x into v_actual from jsonb_array_elements(coalesce(v_layer->'clause_hypotheses','[]'::jsonb)) x order by x->>'id' limit 1;
    elsif v_kind='blocked' then select x into v_actual from jsonb_array_elements(coalesce(v_layer->'blocked_clauses','[]'::jsonb)) x order by x->>'id' limit 1;
    elsif v_kind='summary' then v_actual:=coalesce(v_layer->'summary','{}'::jsonb);
    elsif v_kind='count' then
      if v_bucket='clauses' then v_actual:=jsonb_build_object('count',(select count(*) from jsonb_array_elements(coalesce(v_layer->'clauses','[]'::jsonb)) x where (v_clause_type is null or x->>'clause_type'=v_clause_type)));
      elsif v_bucket='hypotheses' then v_actual:=jsonb_build_object('count',jsonb_array_length(coalesce(v_layer->'clause_hypotheses','[]'::jsonb)));
      else v_actual:=jsonb_build_object('count',jsonb_array_length(coalesce(v_layer->'blocked_clauses','[]'::jsonb))); end if;
    elsif v_kind='provenance' then
      v_candidate_code:=t.input_fixture->>'candidate_code';
      select jsonb_build_object('has_source',exists(select 1 from jsonb_array_elements(coalesce(x->'provenance','[]'::jsonb)) p where p->>'candidate_code'=v_candidate_code)) into v_actual from jsonb_array_elements(coalesce(v_layer->'clauses','[]'::jsonb)) x where x->>'clause_type'=v_clause_type limit 1;
    elsif v_kind='document' then
      v_actual:=jsonb_build_object('sentence1',jsonb_build_object('resolved',jsonb_array_length(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,clause_build_v1,clauses}','[]'::jsonb)),'hypotheses',jsonb_array_length(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,clause_build_v1,clause_hypotheses}','[]'::jsonb))),'sentence2',jsonb_build_object('resolved',jsonb_array_length(coalesce(v_doc#>'{document_graph,sentences,1,analysis,language_graph,clause_build_v1,clauses}','[]'::jsonb)),'hypotheses',jsonb_array_length(coalesce(v_doc#>'{document_graph,sentences,1,analysis,language_graph,clause_build_v1,clause_hypotheses}','[]'::jsonb))));
    elsif v_kind='predicate_parity' then
      v_parent_doc:=public.analyze_text_structural_shadow_v10(t.sentence,'runtime-structural-v1.10');
      v_actual:=jsonb_build_object('equal',coalesce(v_parent_doc#>'{document_graph,sentences,0,analysis,language_graph,predicate_build_v1}','{}'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,predicate_build_v1}','{}'::jsonb));
    elsif v_kind='legacy_clause_parity' then
      v_parent_doc:=public.analyze_text_structural_shadow_v10(t.sentence,'runtime-structural-v1.10');
      v_actual:=jsonb_build_object('equal',coalesce(v_parent_doc#>'{document_graph,sentences,0,analysis,language_graph,clauses}','[]'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,clauses}','[]'::jsonb));
    else v_actual:='{}'::jsonb; end if;
    v_pass:=coalesce(v_actual,'{}'::jsonb) @> coalesce(t.expected_language_graph,'{}'::jsonb);
    insert into public.grammar_golden_test_runs(golden_test_id,runtime_release_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
    values(t.id,v_release_id,'clause-build-golden-v1','grammar-structural-shadow-v11',v_pass,t.input_fixture,coalesce(v_actual,'{}'::jsonb),case when v_pass then '{}'::jsonb else jsonb_build_object('expected',t.expected_language_graph,'actual',v_actual) end,0,clock_timestamp(),clock_timestamp(),v_batch);
    update public.grammar_golden_tests set last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','clause-build-golden-v1'),last_run_at=clock_timestamp(),updated_at=clock_timestamp() where id=t.id;
  end loop;
  if v_count<>24 then raise exception 'Clause Build Golden expected 24 tests, got %',v_count; end if;
  return v_batch;
end;
$function$
