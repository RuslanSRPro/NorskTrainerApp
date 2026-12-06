-- live definition (pg_get_functiondef), overloads: 1

-- args: p_sentence jsonb, p_rule_id uuid
CREATE OR REPLACE FUNCTION public.execute_candidate_constraint_rule_v2(p_sentence jsonb, p_rule_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare r record; v_trigger_keys jsonb:='[]'::jsonb; v_token jsonb; v_reading jsonb; v_effects jsonb; v_matches jsonb:='[]'::jsonb; v_class text; v_match boolean;
begin
 select id,code,pattern_type,pattern,actions,compiler_version,compile_hash into r from public.grammar_rules where id=p_rule_id;
 if r.id is null then return jsonb_build_object('status','not_found','rule_id',p_rule_id); end if;
 if r.pattern_type<>'candidate_constraint' then return jsonb_build_object('status','wrong_pattern_type','rule_id',p_rule_id,'pattern_type',r.pattern_type); end if;
 select coalesce(jsonb_agg(distinct t.trigger_key order by t.trigger_key),'[]'::jsonb) into v_trigger_keys from public.grammar_rule_triggers t where t.rule_id=r.id and t.is_active and t.trigger_type='lexical_class';
 v_effects:=public.execute_scalar_rule_actions_v1(r.actions);
 for v_token in select value from jsonb_array_elements(coalesce(p_sentence#>'{analysis,language_graph,tokens}','[]'::jsonb)) loop
  for v_reading in select value from jsonb_array_elements(coalesce(v_token->'grammar_readings','[]'::jsonb)) loop
   v_match:=false;
   for v_class in select value from jsonb_array_elements_text(coalesce(v_reading->'lexical_classes','[]'::jsonb)) loop
    if v_trigger_keys ? v_class then v_match:=true; exit; end if;
   end loop;
   if v_match then
    v_matches:=v_matches||jsonb_build_array(jsonb_build_object(
     'rule_id',r.id,'rule_code',r.code,'token_index',(v_token->>'token_index')::int,'surface',v_token->>'surface','reading_id',v_reading->>'reading_id','lexical_classes',v_reading->'lexical_classes',
     'effects',v_effects,
     'canonical_score_delta',coalesce((v_reading->>'grammar_score')::int,0),
     'canonical_protected',coalesce((v_reading->>'protected')::boolean,false),
     'score_parity',coalesce((v_reading->>'grammar_score')::int,0)=coalesce((v_effects->>'score_delta')::int,0),
     'protected_parity',coalesce((v_reading->>'protected')::boolean,false)=coalesce((v_effects->>'protected')::boolean,false)
    ));
   end if;
  end loop;
 end loop;
 return jsonb_build_object('version','candidate-constraint-executor-v2','status','executed','rule_id',r.id,'rule_code',r.code,'pattern_type',r.pattern_type,'trigger_keys',v_trigger_keys,'matches',v_matches,'match_count',jsonb_array_length(v_matches),'actions_fully_supported',(v_effects->>'fully_supported')::boolean,'trace_action_materialized',jsonb_array_length(v_effects->'traces')>0,'compiler_version',r.compiler_version,'compile_hash',r.compile_hash);
end;
$function$
