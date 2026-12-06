-- live definition (pg_get_functiondef), overloads: 1

-- args: p_manifest_id uuid
CREATE OR REPLACE FUNCTION public.compare_manifest_compile_to_existing_v1(p_manifest_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare c jsonb; p jsonb; a jsonb; v_items jsonb:='[]'::jsonb; v_exact int:=0; v_sem int:=0; v_total int:=0;
begin
 c:=public.compile_grammar_runtime_manifest_v1(p_manifest_id);
 if c->>'status'<>'compiled' then return c; end if;
 for p in select value from jsonb_array_elements(c->'outputs') loop
   v_total:=v_total+1;
   select jsonb_build_object('code',gr.code,'pattern_type',gr.pattern_type,'rule_type',gr.rule_type,'pattern',gr.pattern,'actions',gr.actions,'parser_actions',gr.parser_actions,'result',gr.result,'compile_hash',gr.compile_hash,'compiler_version',gr.compiler_version)
    into a from public.grammar_rules gr where gr.runtime_manifest_id=p_manifest_id and gr.code=p->>'code' limit 1;
   if a is not null and a->>'pattern_type'=p->>'pattern_type' and a->>'rule_type'=p->>'rule_type' and a->'actions'=p->'actions' and (a->'pattern') @> (p->'pattern') and (p->'pattern') @> (a->'pattern') then v_sem:=v_sem+1; end if;
   if a is not null and a->>'pattern_type'=p->>'pattern_type' and a->>'rule_type'=p->>'rule_type' and a->'actions'=p->'actions' and a->'pattern'=p->'pattern' and a->'parser_actions'=p->'parser_actions' then v_exact:=v_exact+1; end if;
   v_items:=v_items||jsonb_build_array(jsonb_build_object('planned',p,'existing',a,'semantic_parity',a is not null and a->>'pattern_type'=p->>'pattern_type' and a->>'rule_type'=p->>'rule_type' and a->'actions'=p->'actions' and a->'pattern'=p->'pattern','exact_ir_parity',a is not null and a->'pattern'=p->'pattern' and a->'actions'=p->'actions' and a->'parser_actions'=p->'parser_actions'));
 end loop;
 return jsonb_build_object('version','manifest-compiler-parity-v1','manifest_id',p_manifest_id,'planned_outputs',v_total,'semantic_parity_count',v_sem,'exact_ir_parity_count',v_exact,'all_semantic_parity',v_sem=v_total,'all_exact_ir_parity',v_exact=v_total,'items',v_items);
end;
$function$
