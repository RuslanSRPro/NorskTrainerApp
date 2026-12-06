-- live definition (pg_get_functiondef), overloads: 1

-- args: p_manifest_id uuid
CREATE OR REPLACE FUNCTION public.materialize_grammar_runtime_manifest_v2(p_manifest_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare c jsonb; o jsonb; t jsonb; m record; v_rule_id uuid; v_ids jsonb:='[]'::jsonb; s record;
begin
 c:=public.compile_grammar_runtime_manifest_v2(p_manifest_id);
 if c->>'status'<>'compiled' then return c; end if;
 select * into m from public.grammar_runtime_manifests where id=p_manifest_id;
 if exists(select 1 from jsonb_array_elements(c->'outputs') x join public.grammar_rules gr on gr.code=x->>'code') then
   return jsonb_build_object('status','conflict_existing_rule_code','manifest_id',p_manifest_id,'manifest_code',m.code,'no_write',true);
 end if;
 for o in select value from jsonb_array_elements(c->'outputs') loop
   insert into public.grammar_rules(
     code,category,subcategory,name_no,name_en,name_ru,description,pattern,result,actions,explanations,priority,base_confidence,scope,rule_type,is_active,version,
     pattern_type,parser_actions,learning_explanation,diagnostics,examples,topic_id,runtime_manifest_id,compiler_version,compile_hash
   ) values (
     o->>'code',coalesce(o->>'runtime_family','runtime'),o->>'pattern_type',m.code,null,null,
     jsonb_build_object('compiled_from_manifest',m.code,'compiler_version','grammar-runtime-compiler-v2'),
     o->'pattern',o->'result',o->'actions',coalesce(m.explanation,'{}'::jsonb),100,1.0,'token',o->>'rule_type',false,1,
     o->>'pattern_type',o->'parser_actions',coalesce(m.explanation,'{}'::jsonb),'{}'::jsonb,'[]'::jsonb,m.topic_id,m.id,'grammar-runtime-compiler-v2',o->>'compile_hash'
   ) returning id into v_rule_id;
   for s in select ms.candidate_id,ms.source_role,k.source_id,k.source_section,k.source_pdf_page_from,k.source_pdf_page_to,k.source_printed_page_from,k.source_printed_page_to,k.source_excerpt
            from public.grammar_runtime_manifest_sources ms join public.grammar_knowledge_candidates k on k.id=ms.candidate_id where ms.manifest_id=m.id loop
     insert into public.grammar_rule_sources(grammar_rule_id,source_id,candidate_id,source_section,source_pdf_page_from,source_pdf_page_to,source_printed_page_from,source_printed_page_to,source_excerpt,verification_status,is_primary_source,verified_at,verified_by,notes)
     values(v_rule_id,s.source_id,s.candidate_id,s.source_section,s.source_pdf_page_from,s.source_pdf_page_to,s.source_printed_page_from,s.source_printed_page_to,s.source_excerpt,'source_verified',s.source_role='primary',now(),'grammar-runtime-compiler-v2','Materialized from validated manifest source provenance.');
   end loop;
   for t in select value from jsonb_array_elements(coalesce(o->'triggers','[]'::jsonb)) loop
     insert into public.grammar_rule_triggers(rule_id,execution_phase,trigger_type,trigger_key,trigger_value,priority,is_active)
     values(v_rule_id,t->>'execution_phase',t->>'trigger_type',t->>'trigger_key',coalesce(t->'trigger_value','{}'::jsonb),coalesce((t->>'priority')::int,100),coalesce((t->>'is_active')::boolean,true));
   end loop;
   v_ids:=v_ids||jsonb_build_array(jsonb_build_object('rule_id',v_rule_id,'rule_code',o->>'code'));
 end loop;
 return jsonb_build_object('status','materialized','compiler_version','grammar-runtime-compiler-v2','manifest_id',m.id,'manifest_code',m.code,'rules',v_ids,'global_activation',false);
end;
$function$
