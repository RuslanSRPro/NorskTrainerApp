-- live definition (pg_get_functiondef), overloads: 1

-- args: p_suite_code text
CREATE OR REPLACE FUNCTION public.representative_rule_suite_execution_audit_v2(p_suite_code text DEFAULT 'representative-rule-suite-v1'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare s record; rules jsonb; a jsonb; item jsonb; items jsonb:='[]'::jsonb; total int:=0; compiled int:=0; ready int:=0; blocked int:=0; uncompiled int:=0; reference_count int:=0; new_cap int:=0;
begin
 for s in select * from public.grammar_representative_rule_suite_v1 where suite_code=p_suite_code order by ordinal loop
   total:=total+1;
   rules:='[]'::jsonb;
   for a in
     select public.assess_runtime_rule_execution_v2(gr.id)
     from public.grammar_rule_sources gs join public.grammar_rules gr on gr.id=gs.grammar_rule_id
     where gs.candidate_id=s.candidate_id order by gr.code
   loop rules:=rules||jsonb_build_array(a); end loop;
   if jsonb_array_length(rules)>0 then
     compiled:=compiled+1;
     if exists(select 1 from jsonb_array_elements(rules) x where coalesce((x->>'ready_without_runtime_code_change')::boolean,false))
        and not exists(select 1 from jsonb_array_elements(rules) x where x->>'execution_status' in ('unsupported','unsupported_actions','registered_but_operation_unmapped')) then
       ready:=ready+1;
       item:=jsonb_build_object('candidate_state','compiled_ready_or_mixed_ready','ready_without_runtime_code_change',true);
     else
       blocked:=blocked+1;
       item:=jsonb_build_object('candidate_state','compiled_but_upstream_blocked','ready_without_runtime_code_change',false);
     end if;
   elsif s.expected_current_state='reference_or_interpretive' then
     reference_count:=reference_count+1; item:=jsonb_build_object('candidate_state','reference_or_interpretive','ready_without_runtime_code_change',false);
   elsif s.expected_current_state='new_generic_capability_required' then
     new_cap:=new_cap+1; item:=jsonb_build_object('candidate_state','new_generic_capability_required','ready_without_runtime_code_change',false);
   else
     uncompiled:=uncompiled+1; item:=jsonb_build_object('candidate_state','runtime_or_source_without_compiled_rule','ready_without_runtime_code_change',false);
   end if;
   items:=items||jsonb_build_array(jsonb_build_object('ordinal',s.ordinal,'chapter',s.chapter,'candidate_id',s.candidate_id,'candidate_code',s.candidate_code,'capability_family',s.capability_family,'execution_assessments',rules)||item);
 end loop;
 return jsonb_build_object('version','representative-rule-suite-execution-audit-v2','suite_code',p_suite_code,'status','audited','items',items,
  'summary',jsonb_build_object('sample_size',total,'compiled_candidates',compiled,'compiled_candidates_ready_without_runtime_code_change',ready,'compiled_candidates_blocked',blocked,'runtime_or_source_without_compiled_rule',uncompiled,'new_generic_capability_required',new_cap,'reference_or_interpretive',reference_count,'bulk_activation_ready',false));
end;
$function$
