-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_construction_recognition_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.8'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_status text; v_batch uuid:=gen_random_uuid(); t record; v_doc jsonb; v_actual jsonb; v_pass boolean; v_count int:=0;
  v_family text; v_surface text; v_c1 jsonb; v_c2 jsonb;
begin
  select r.id,r.status into v_release_id,v_status from public.grammar_runtime_releases r where r.code=p_release_code for update;
  if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
  if v_status not in ('build','golden') then raise exception 'Construction Golden accepts build/golden, got %',v_status; end if;

  for t in select * from public.grammar_golden_tests where code like 'gt.construction_recognition_v1.%' and status<>'disabled' order by code loop
    v_count:=v_count+1;
    v_doc:=public.analyze_text_structural_shadow_v8(t.sentence,p_release_code);
    v_family:=t.input_fixture->>'family'; v_surface:=t.input_fixture->>'surface';

    if t.input_fixture->>'kind'='construction' then
      select x into v_actual from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,construction_recognition_v1,constructions}','[]'::jsonb)) x
      where x->>'family'=v_family and (v_surface is null or x->>'surface'=v_surface) order by x->>'id' limit 1;
    elsif t.input_fixture->>'kind'='blocked' then
      select x into v_actual from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,construction_recognition_v1,blocked_events}','[]'::jsonb)) x
      where x->>'family'=v_family order by x->>'span_start' limit 1;
    elsif t.input_fixture->>'kind'='summary' then
      v_actual:=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,construction_recognition_v1,summary}','{}'::jsonb);
    elsif t.input_fixture->>'kind'='family_count' then
      v_actual:=jsonb_build_object('count',(select count(*) from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,construction_recognition_v1,constructions}','[]'::jsonb)) x where x->>'family'=v_family));
    elsif t.input_fixture->>'kind'='surface_count' then
      v_actual:=jsonb_build_object('count',(select count(*) from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,construction_recognition_v1,constructions}','[]'::jsonb)) x where x->>'family'=v_family and x->>'surface'=v_surface));
    elsif t.input_fixture->>'kind'='document' then
      select x into v_c1 from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,construction_recognition_v1,constructions}','[]'::jsonb)) x where x->>'family'='modal_auxiliary_bare_infinitive' limit 1;
      select x into v_c2 from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,1,analysis,language_graph,construction_recognition_v1,constructions}','[]'::jsonb)) x where x->>'family'='copular_predicative' limit 1;
      v_actual:=jsonb_build_object('sentence1',coalesce(v_c1,'{}'::jsonb),'sentence2',coalesce(v_c2,'{}'::jsonb));
    else
      v_actual:='{}'::jsonb;
    end if;

    v_pass:=coalesce(v_actual,'{}'::jsonb) @> coalesce(t.expected_language_graph,'{}'::jsonb);
    insert into public.grammar_golden_test_runs(golden_test_id,runtime_release_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
    values(t.id,v_release_id,'construction-recognition-golden-v1','grammar-structural-shadow-v8',v_pass,t.input_fixture,coalesce(v_actual,'{}'::jsonb),case when v_pass then '{}'::jsonb else jsonb_build_object('expected',t.expected_language_graph,'actual',v_actual) end,0,clock_timestamp(),clock_timestamp(),v_batch);
    update public.grammar_golden_tests set last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','construction-recognition-golden-v1'),last_run_at=clock_timestamp(),updated_at=clock_timestamp() where id=t.id;
  end loop;
  if v_count<>23 then raise exception 'Construction Recognition Golden expected 23 tests, got %',v_count; end if;
  return v_batch;
end;
$function$
