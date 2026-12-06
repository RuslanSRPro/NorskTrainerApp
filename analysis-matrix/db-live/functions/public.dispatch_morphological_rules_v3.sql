-- live definition (pg_get_functiondef), overloads: 1

-- args: p_surface text, p_selected_lemma text, p_selected_pos text, p_release_code text
CREATE OR REPLACE FUNCTION public.dispatch_morphological_rules_v3(p_surface text, p_selected_lemma text, p_selected_pos text, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare lx jsonb; lid uuid; lpos text; r record; a record; src text; tgt text; intermediate text; final_form text; items jsonb:='[]'::jsonb; matched jsonb:='[]'::jsonb; top_priority int; distinct_features int; chosen jsonb; features jsonb;
begin
 lx:=public.resolve_lexeme_for_surface_v1(p_surface,p_selected_lemma,p_selected_pos);
 lid:=nullif(lx->>'lexeme_id','')::uuid; lpos:=lx->>'pos';
 if lid is null then return jsonb_build_object('version','morphological-rule-dispatcher-v3','status','no_evidence','lexeme_resolution',lx,'matches','[]'::jsonb); end if;
 for r in
   select gr.id,gr.code,gr.priority,gr.pattern,coalesce(rr.metadata,'{}'::jsonb) membership
   from public.grammar_runtime_releases rel join public.grammar_runtime_release_rules rr on rr.release_id=rel.id and rr.is_enabled
   join public.grammar_rules gr on gr.id=rr.rule_id
   where rel.code=p_release_code and gr.pattern_type='morphological_inflection'
     and coalesce(rr.metadata->>'composition_role',gr.pattern->>'composition_role','primary')='primary'
   order by gr.priority desc,gr.code
 loop
   if not exists(select 1 from public.grammar_morph_form_registry_v1 x where x.pos=lpos and x.form_key=r.pattern->>'source_form_key' and x.is_active)
      or not exists(select 1 from public.grammar_morph_form_registry_v1 x where x.pos=lpos and x.form_key=r.pattern->>'target_form_key' and x.is_active) then continue; end if;
   select f.value into src from public.lexeme_form_variants f where f.lexeme_id=lid and f.form_key=r.pattern->>'source_form_key' and f.verification_status='source_verified' order by f.is_primary desc nulls last,f.is_main desc nulls last,f.variant_rank nulls last,f.value limit 1;
   select f.value into tgt from public.lexeme_form_variants f where f.lexeme_id=lid and f.form_key=r.pattern->>'target_form_key' and f.verification_status='source_verified' order by f.is_primary desc nulls last,f.is_main desc nulls last,f.variant_rank nulls last,f.value limit 1;
   if src is null or tgt is null then continue; end if;
   intermediate:=public.apply_morph_string_operation_v1(src,r.pattern); features:=public.morph_form_key_features_v2(lpos,r.pattern->>'target_form_key');
   items:=items||jsonb_build_array(jsonb_build_object('rule_code',r.code,'lexeme_pos',lpos,'source_form',src,'target_form',tgt,'intermediate',intermediate,'composition_domain',r.membership->>'composition_domain','composition_group',r.membership->>'composition_group'));
   if intermediate=tgt and lower(tgt)=lower(p_surface) then
     matched:=matched||jsonb_build_array(jsonb_build_object('rule_id',r.id,'rule_code',r.code,'priority',r.priority,'target_form_key',r.pattern->>'target_form_key','features',features,'execution_path','direct','source_form',src,'target_form',tgt,'lexeme_pos',lpos));
   elsif intermediate is not null and intermediate<>tgt and lower(tgt)=lower(p_surface) and nullif(r.membership->>'composition_group','') is not null then
     for a in
       select gr.id,gr.code,gr.priority,gr.pattern,coalesce(rr.metadata,'{}'::jsonb) membership
       from public.grammar_runtime_releases rel2 join public.grammar_runtime_release_rules rr on rr.release_id=rel2.id and rr.is_enabled
       join public.grammar_rules gr on gr.id=rr.rule_id
       where rel2.code=p_release_code and gr.pattern_type='morphological_inflection'
         and coalesce(rr.metadata->>'composition_role',gr.pattern->>'composition_role')='post_transform_adjustment'
         and rr.metadata->>'composition_domain'=r.membership->>'composition_domain'
         and rr.metadata->>'composition_group'=r.membership->>'composition_group'
       order by gr.priority desc,gr.code
     loop
       final_form:=public.apply_morph_string_operation_v1(intermediate,a.pattern);
       if final_form=tgt then matched:=matched||jsonb_build_array(jsonb_build_object('rule_id',r.id,'rule_code',r.code,'priority',greatest(r.priority,a.priority),'target_form_key',r.pattern->>'target_form_key','features',features,'execution_path','composed_two_step','source_form',src,'intermediate_form',intermediate,'target_form',tgt,'lexeme_pos',lpos,'composition_rule_id',a.id,'composition_rule_code',a.code,'composition_domain',r.membership->>'composition_domain','composition_group',r.membership->>'composition_group')); end if;
     end loop;
   end if;
 end loop;
 if jsonb_array_length(matched)=0 then return jsonb_build_object('version','morphological-rule-dispatcher-v3','status','no_match','lexeme_resolution',lx,'evaluated',items,'matches',matched); end if;
 select max((x->>'priority')::int) into top_priority from jsonb_array_elements(matched) x;
 select count(distinct coalesce(x->'features','null'::jsonb)) into distinct_features from jsonb_array_elements(matched) x where (x->>'priority')::int=top_priority;
 if distinct_features>1 then return jsonb_build_object('version','morphological-rule-dispatcher-v3','status','conflict','priority',top_priority,'lexeme_resolution',lx,'matches',matched); end if;
 select x into chosen from jsonb_array_elements(matched) x where (x->>'priority')::int=top_priority order by case when x->>'execution_path'='composed_two_step' then 0 else 1 end,x->>'rule_code' limit 1;
 return jsonb_build_object('version','morphological-rule-dispatcher-v3','status','resolved','priority',top_priority,'lexeme_resolution',lx,'selected',chosen,'matches',matched,'evaluated',items);
end;$function$
