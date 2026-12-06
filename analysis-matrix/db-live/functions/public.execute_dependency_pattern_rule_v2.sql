-- live definition (pg_get_functiondef), overloads: 1

-- args: p_sentence jsonb, p_rule_id uuid
CREATE OR REPLACE FUNCTION public.execute_dependency_pattern_rule_v2(p_sentence jsonb, p_rule_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare r record; v_relation text; v_action jsonb; v_effects jsonb; v_clause jsonb; v_pred jsonb; v_tok jsonb; v_edges jsonb:='[]'::jsonb; v_adapters jsonb:='[]'::jsonb;
 v_source_ref text; v_target_ref text; v_source_spec jsonb; v_target_spec jsonb; v_source_idx int; v_target_id text; v_source_surface text; v_target_surface text; v_canonical boolean;
begin
 select id,code,pattern_type,pattern,actions,compiler_version,compile_hash into r from public.grammar_rules where id=p_rule_id;
 if r.id is null then return jsonb_build_object('status','not_found','rule_id',p_rule_id); end if;
 if r.pattern_type<>'dependency_pattern' then return jsonb_build_object('status','wrong_pattern_type','rule_id',p_rule_id,'pattern_type',r.pattern_type); end if;
 v_source_ref:=r.pattern->>'source_ref'; v_target_ref:=r.pattern->>'target_ref';
 v_source_spec:=r.pattern#>array['bindings',v_source_ref]; v_target_spec:=r.pattern#>array['bindings',v_target_ref];
 select value into v_action from jsonb_array_elements(coalesce(r.actions,'[]'::jsonb)) where value->>'action'='create_dependency' limit 1;
 v_relation:=coalesce(v_action->>'relation',r.pattern->>'relation');
 v_effects:=public.execute_scalar_rule_actions_v1(r.actions);
 for v_clause in select value from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,clause_build_v1,clauses}','[]'::jsonb)) where value->>'status'='resolved' loop
  if coalesce(r.pattern#>>'{bindings,clause,where,right}','finite')='finite' and v_clause->>'clause_type'<>'finite' then continue; end if;
  v_source_idx:=null; v_target_id:=null; v_source_surface:=null; v_target_surface:=null; v_pred:=null; v_tok:=null;
  if v_source_spec->>'entity'='token' and (v_source_spec::text like '%clause.subject_token_index%') then
   v_source_idx:=nullif(v_clause->>'subject_token_index','')::int;
   select value into v_tok from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,tokens}','[]'::jsonb)) where (value->>'token_index')::int=v_source_idx limit 1;
   v_source_surface:=v_tok->>'surface';
   v_adapters:=v_adapters||jsonb_build_array(jsonb_build_object('binding',v_source_ref,'legacy_ref','clause.subject_token_index','v2_ref','clause.subject_token_index','status','adapted'));
  end if;
  if v_target_spec->>'entity' in ('phrase','predicate') and ((v_target_spec::text like '%clause.predicate_phrase_id%') or (v_target_spec::text like '%clause.predicate_id%')) then
   v_target_id:=v_clause->>'predicate_id';
   select value into v_pred from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,predicate_build_v1,predicates}','[]'::jsonb)) where value->>'id'=v_target_id limit 1;
   v_target_surface:=v_pred->>'surface';
   v_adapters:=v_adapters||jsonb_build_array(jsonb_build_object('binding',v_target_ref,'legacy_ref',case when v_target_spec::text like '%predicate_phrase_id%' then 'clause.predicate_phrase_id' else 'clause.predicate_id' end,'v2_ref','clause.predicate_id','entity_upgrade',case when v_target_spec->>'entity'='phrase' then 'phrase->predicate' else 'none' end,'status','adapted'));
  end if;
  if v_source_idx is null or v_target_id is null then continue; end if;
  select exists(select 1 from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,dependency_build_v2,dependencies}','[]'::jsonb)) d where d->>'relation'=v_relation and nullif(d->>'source_token_index','')::int=v_source_idx and d->>'target_id'=v_target_id) into v_canonical;
  v_edges:=v_edges||jsonb_build_array(jsonb_build_object('id','rexec:dep:'||v_relation||':t'||v_source_idx||':'||v_target_id,'status','resolved','relation',v_relation,'source_entity','token','source_token_index',v_source_idx,'source_surface',v_source_surface,'target_entity','predicate','target_id',v_target_id,'target_surface',v_target_surface,'clause_id',v_clause->>'id','rule_id',r.id,'rule_code',r.code,'reason_code',v_action->>'reason_code','trace_events',v_effects->'traces','canonical_v2_parity',v_canonical));
 end loop;
 return jsonb_build_object('version','dependency-pattern-executor-v2','status','executed','rule_id',r.id,'rule_code',r.code,'relation',v_relation,'source_ref',v_source_ref,'target_ref',v_target_ref,'dependencies',v_edges,'dependency_count',jsonb_array_length(v_edges),'adapter_events',v_adapters,'actions_fully_supported',(v_effects->>'fully_supported')::boolean,'trace_action_materialized',jsonb_array_length(v_effects->'traces')>0,'hardcoded_rule_code',false,'compiler_version',r.compiler_version,'compile_hash',r.compile_hash);
end;
$function$
