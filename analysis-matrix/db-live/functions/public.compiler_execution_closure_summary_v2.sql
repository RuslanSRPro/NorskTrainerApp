-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.compiler_execution_closure_summary_v2(p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare c record; exact_manifests int:=0; manifests int:=0; outputs int:=0; exact_outputs int:=0; plans int:=0; e jsonb; rep jsonb; rel record; inh jsonb;
begin
 for c in select m.id,public.compare_manifest_compile_to_existing_v1(m.id) p from public.grammar_runtime_manifests m loop
   manifests:=manifests+1; outputs:=outputs+coalesce((c.p->>'planned_outputs')::int,0); exact_outputs:=exact_outputs+coalesce((c.p->>'exact_ir_parity_count')::int,0);
   if coalesce((c.p->>'all_exact_ir_parity')::boolean,false) then exact_manifests:=exact_manifests+1; end if;
 end loop;
 select count(*) into plans from public.grammar_runtime_compiler_plans_v1 where compiler_contract='grammar-runtime-compiler-v1' and status='validated';
 e:=public.execution_family_closure_audit_v2(p_release_code);
 rep:=public.representative_rule_suite_execution_audit_v2('representative-rule-suite-v1');
 select code,metadata into rel from public.grammar_runtime_releases where code=p_release_code;
 if rel.code is null then return jsonb_build_object('status','release_not_found','release_code',p_release_code); end if;
 inh:=public.validate_runtime_child_release_inheritance_v1(p_release_code,rel.metadata->>'parent_release');
 return jsonb_build_object('version','compiler-execution-closure-v2','status','audited','release_code',p_release_code,
   'compiler',jsonb_build_object('contract','grammar-runtime-compiler-v1','manifest_count',manifests,'exact_parity_manifests',exact_manifests,'compiled_output_count',outputs,'exact_parity_outputs',exact_outputs,'validated_compiler_plans',plans,'pure_compile',true,'materializer_separate',true,'materializer_default_activation',false,'compiler_closed',manifests=exact_manifests and outputs=exact_outputs and manifests>0),
   'execution',e,
   'representative_suite',rep,
   'inheritance',inh,
   'summary',jsonb_build_object(
     'compiler_closed',manifests=exact_manifests and outputs=exact_outputs and manifests>0,
     'pattern_registry_complete_for_current_compiled_rules',(e#>>'{summary,unsupported_or_unmapped}')::int=0,
     'current_compiled_rules_ready',(e#>>'{summary,ready_without_runtime_code_change}')::int,
     'current_compiled_rules_upstream_blocked',(e#>>'{summary,registered_but_blocked}')::int,
     'bulk_activation_ready',false,
     'next_closure','Upstream Capability Closure V1'
   )
 );
end;
$function$
