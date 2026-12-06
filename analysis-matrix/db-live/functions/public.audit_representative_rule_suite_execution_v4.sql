-- live definition (pg_get_functiondef), overloads: 1

-- args: p_suite_code text
CREATE OR REPLACE FUNCTION public.audit_representative_rule_suite_execution_v4(p_suite_code text DEFAULT 'representative-rule-suite-v1'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare s record; a jsonb; ass jsonb; items jsonb:='[]'::jsonb; compiled int:=0; fullready int:=0; partial int:=0; blocked int:=0; sourceonly int:=0; newcap int:=0; refonly int:=0; rulecount int; readyrules int;
begin
 for s in select * from public.grammar_representative_rule_suite_v1 where suite_code=p_suite_code order by ordinal loop
   ass:='[]'::jsonb; rulecount:=0; readyrules:=0;
   for a in select public.assess_runtime_rule_execution_v4(gr.id) x from public.grammar_rule_sources gs join public.grammar_rules gr on gr.id=gs.grammar_rule_id where gs.candidate_id=s.candidate_id order by gr.code loop
      rulecount:=rulecount+1; if coalesce((a->>'ready_without_runtime_code_change')::boolean,false) then readyrules:=readyrules+1; end if; ass:=ass||jsonb_build_array(a);
   end loop;
   if rulecount>0 then
     compiled:=compiled+1;
     if readyrules=rulecount then fullready:=fullready+1; elsif readyrules>0 then partial:=partial+1; else blocked:=blocked+1; end if;
   elsif s.expected_current_state in ('source_consumed_but_not_compiled','source_consumed_partial_semantics','runtime_capability_exists_not_rule_driven','source_to_morphology_mapping_required') then sourceonly:=sourceonly+1;
   elsif s.expected_current_state='new_generic_capability_required' then newcap:=newcap+1;
   elsif s.expected_current_state='reference_or_interpretive' then refonly:=refonly+1; end if;
   items:=items||jsonb_build_array(jsonb_build_object('ordinal',s.ordinal,'chapter',s.chapter,'candidate_code',s.candidate_code,'capability_family',s.capability_family,'compiled_rule_count',rulecount,'ready_rule_count',readyrules,'execution_assessments',ass,
     'candidate_state',case when rulecount>0 and readyrules=rulecount then 'compiled_ready' when rulecount>0 and readyrules>0 then 'compiled_partially_ready_upstream_blocked' when rulecount>0 then 'compiled_upstream_blocked' else s.expected_current_state end));
 end loop;
 return jsonb_build_object('version','representative-rule-suite-execution-audit-v4','status','audited','suite_code',p_suite_code,'items',items,
  'summary',jsonb_build_object('sample_size',(select count(*) from public.grammar_representative_rule_suite_v1 where suite_code=p_suite_code),'compiled_candidates',compiled,'compiled_candidates_fully_ready',fullready,'compiled_candidates_partially_ready',partial,'compiled_candidates_fully_blocked',blocked,'runtime_or_source_without_compiled_rule',sourceonly,'new_generic_capability_required',newcap,'reference_or_interpretive',refonly,'current_compiled_sample_structurally_closed',compiled>0 and fullready=compiled and partial=0 and blocked=0,'bulk_activation_ready',false));
end;
$function$
