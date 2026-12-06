-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_construction_resolution_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.9'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_status text; v_batch uuid:=gen_random_uuid(); t record; v_doc jsonb; v_parent_doc jsonb; v_actual jsonb; v_pass boolean; v_count int:=0;
  v_resolution jsonb; v_family text; v_surface text; v_kind text; v_candidate_code text; v_analysis jsonb;
begin
  select r.id,r.status into v_release_id,v_status from public.grammar_runtime_releases r where r.code=p_release_code for update;
  if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
  if v_status not in ('build','golden') then raise exception 'Construction Resolution Golden accepts build/golden, got %',v_status; end if;

  for t in select * from public.grammar_golden_tests where code like 'gt.construction_resolution_v1.%' and status<>'disabled' order by code loop
    v_count:=v_count+1; v_kind:=t.input_fixture->>'kind'; v_family:=t.input_fixture->>'family'; v_surface:=t.input_fixture->>'surface';

    if v_kind like 'synthetic_%' then
      v_analysis:=t.input_fixture->'analysis';
      v_resolution:=public.resolve_constructions_v1(v_analysis,p_release_code);
      v_doc:=null;
    else
      v_doc:=public.analyze_text_structural_shadow_v9(t.sentence,p_release_code);
      v_resolution:=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,construction_resolution_v1}','{}'::jsonb);
    end if;

    if v_kind='decision' then
      select x into v_actual from jsonb_array_elements(coalesce(v_resolution->'construction_decisions','[]'::jsonb)) x
      where (v_family is null or x->>'family'=v_family) and (v_surface is null or x->>'surface'=v_surface) order by x->>'construction_id' limit 1;
    elsif v_kind='group' then
      select g into v_actual from jsonb_array_elements(coalesce(v_resolution->'resolution_groups','[]'::jsonb)) g
      where exists(select 1 from jsonb_array_elements(coalesce(v_resolution->'construction_decisions','[]'::jsonb)) d where d->>'group_id'=g->>'group_id' and (v_surface is null or d->>'surface'=v_surface)) limit 1;
    elsif v_kind='blocked' then
      select x into v_actual from jsonb_array_elements(coalesce(v_resolution->'unresolved_blocked_events','[]'::jsonb)) x where x->>'family'=v_family limit 1;
    elsif v_kind='blocked_group' then
      select g into v_actual from jsonb_array_elements(coalesce(v_resolution->'resolution_groups','[]'::jsonb)) g
      where g->>'status'='blocked' and exists(select 1 from jsonb_array_elements(coalesce(g->'blocked_events','[]'::jsonb)) b where b->>'family'=v_family) limit 1;
    elsif v_kind='decision_count' then
      v_actual:=jsonb_build_object('count',(select count(*) from jsonb_array_elements(coalesce(v_resolution->'construction_decisions','[]'::jsonb)) x
        where (t.input_fixture->>'decision' is null or x->>'decision'=t.input_fixture->>'decision') and (v_family is null or x->>'family'=v_family)));
    elsif v_kind='relation_count' then
      v_actual:=jsonb_build_object('count',(select count(*) from jsonb_array_elements(coalesce(v_resolution->'resolved_relations','[]'::jsonb)) x where x->>'relation'=t.input_fixture->>'relation'));
    elsif v_kind='relation' then
      select x into v_actual from jsonb_array_elements(coalesce(v_resolution->'resolved_relations','[]'::jsonb)) x where x->>'reason_code'=t.input_fixture->>'reason_code' limit 1;
    elsif v_kind='decision_provenance' then
      v_candidate_code:=t.input_fixture->>'candidate_code';
      select jsonb_build_object('has_source',exists(select 1 from jsonb_array_elements(coalesce(x->'provenance','[]'::jsonb)) p where p->>'candidate_code'=v_candidate_code)) into v_actual
      from jsonb_array_elements(coalesce(v_resolution->'construction_decisions','[]'::jsonb)) x where x->>'family'=v_family limit 1;
    elsif v_kind='summary' then
      v_actual:=coalesce(v_resolution->'summary','{}'::jsonb);
    elsif v_kind='document' then
      v_actual:=jsonb_build_object(
        'sentence1',(select jsonb_build_object('decision',x->>'decision') from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,construction_resolution_v1,construction_decisions}','[]'::jsonb)) x limit 1),
        'sentence2',(select jsonb_build_object('decision',x->>'decision') from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,1,analysis,language_graph,construction_resolution_v1,construction_decisions}','[]'::jsonb)) x limit 1)
      );
    elsif v_kind='recognition_parity' then
      v_parent_doc:=public.analyze_text_structural_shadow_v8(t.sentence,'runtime-structural-v1.8');
      v_actual:=jsonb_build_object('equal',coalesce(v_parent_doc#>'{document_graph,sentences,0,analysis,language_graph,construction_recognition_v1}','{}'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,construction_recognition_v1}','{}'::jsonb));
    elsif v_kind='synthetic_relation' then
      select x into v_actual from jsonb_array_elements(coalesce(v_resolution->'resolved_relations','[]'::jsonb)) x limit 1;
    elsif v_kind='synthetic_group' then
      select x into v_actual from jsonb_array_elements(coalesce(v_resolution->'resolution_groups','[]'::jsonb)) x limit 1;
    else
      v_actual:='{}'::jsonb;
    end if;

    v_pass:=coalesce(v_actual,'{}'::jsonb) @> coalesce(t.expected_language_graph,'{}'::jsonb);
    insert into public.grammar_golden_test_runs(golden_test_id,runtime_release_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
    values(t.id,v_release_id,'construction-resolution-golden-v1','grammar-structural-shadow-v9',v_pass,t.input_fixture,coalesce(v_actual,'{}'::jsonb),case when v_pass then '{}'::jsonb else jsonb_build_object('expected',t.expected_language_graph,'actual',v_actual) end,0,clock_timestamp(),clock_timestamp(),v_batch);
    update public.grammar_golden_tests set last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','construction-resolution-golden-v1'),last_run_at=clock_timestamp(),updated_at=clock_timestamp() where id=t.id;
  end loop;
  if v_count<>24 then raise exception 'Construction Resolution Golden expected 24 tests, got %',v_count; end if;
  return v_batch;
end;
$function$
