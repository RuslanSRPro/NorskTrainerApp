-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ir jsonb, p_pattern_type text, p_branch_id text
CREATE OR REPLACE FUNCTION public.runtime_compiler_actions_v1(p_ir jsonb, p_pattern_type text, p_branch_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare outj jsonb:='[]'::jsonb; a jsonb; schema_ref text;
begin
 if p_pattern_type<>'relative_order' or p_branch_id is null then return coalesce(p_ir->'actions','[]'::jsonb); end if;
 for a in select value from jsonb_array_elements(coalesce(p_ir->'actions','[]'::jsonb)) loop
   if a->>'action'='add_interpretation' then
     outj:=outj||jsonb_build_array(jsonb_set(a,'{when}',case when p_branch_id='A'
       then jsonb_build_object('op','before','left',jsonb_build_object('ref','finite.position'),'right',jsonb_build_object('ref','adv.position'))
       else jsonb_build_object('op','before','left',jsonb_build_object('ref','adv.position'),'right',jsonb_build_object('ref','finite.position')) end,true));
   elsif a->>'action'='emit_diagnostic' and a#>>'{when,all,0,right}'=p_branch_id then
     outj:=outj||jsonb_build_array(a);
   end if;
 end loop;
 return outj;
end;
$function$
