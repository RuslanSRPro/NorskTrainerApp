-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ir jsonb, p_pattern_type text, p_branch_id text
CREATE OR REPLACE FUNCTION public.runtime_compiler_pattern_v1(p_ir jsonb, p_pattern_type text, p_branch_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v jsonb; v_binding text; v_required jsonb; v_sat jsonb; v_violation jsonb;
begin
 v:=coalesce(p_ir,'{}'::jsonb)
    -'code'-'source'-'actions'-'runtime'-'compiler'-'generation'-'explanation'-'dependencies'-'language_scope'-'ir_version';
 v:=v||jsonb_build_object('manifest_code',p_ir->>'code','runtime_ir_version',coalesce(p_ir->>'ir_version','1.0'));
 if p_pattern_type='candidate_constraint' then
   select key into v_binding from jsonb_each(coalesce(p_ir->'bindings','{}'::jsonb)) limit 1;
   if v_binding is not null then v:=v||jsonb_build_object('binding_ref',v_binding); end if;
 elsif p_pattern_type='relative_order' and p_branch_id is not null then
   if p_branch_id='A' then
     v_required:=jsonb_build_array('finite','adv');
     v_sat:=jsonb_build_object('op','before','left',jsonb_build_object('ref','finite.position'),'right',jsonb_build_object('ref','adv.position'));
     v_violation:=jsonb_build_object('op','before','left',jsonb_build_object('ref','adv.position'),'right',jsonb_build_object('ref','finite.position'));
   else
     v_required:=jsonb_build_array('adv','finite');
     v_sat:=jsonb_build_object('op','before','left',jsonb_build_object('ref','adv.position'),'right',jsonb_build_object('ref','finite.position'));
     v_violation:=jsonb_build_object('op','before','left',jsonb_build_object('ref','finite.position'),'right',jsonb_build_object('ref','adv.position'));
   end if;
   v:=v||jsonb_build_object('branch_id',p_branch_id,'required_order',v_required,'satisfaction_condition',v_sat,'violation_condition',v_violation);
   v:=jsonb_set(v,'{condition}',jsonb_build_object('all',jsonb_build_array(
     jsonb_build_object('op','eq','left',jsonb_build_object('ref','clause.schema'),'right',p_branch_id),
     jsonb_build_object('op','exists','left',jsonb_build_object('ref','finite.position')),
     jsonb_build_object('op','exists','left',jsonb_build_object('ref','adv.position'))
   )),true);
 end if;
 return v;
end;
$function$
