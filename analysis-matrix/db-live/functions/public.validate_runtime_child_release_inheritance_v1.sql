-- live definition (pg_get_functiondef), overloads: 2

-- args: p_child_code text
CREATE OR REPLACE FUNCTION public.validate_runtime_child_release_inheritance_v1(p_child_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare p_parent text;
begin
  select metadata->>'parent_release' into p_parent from public.grammar_runtime_releases where code=p_child_code;
  if p_parent is null then return jsonb_build_object('valid',false,'status','parent_release_missing','child',p_child_code); end if;
  return public.validate_runtime_child_release_inheritance_v1(p_child_code,p_parent);
end;
$function$

-- args: p_child_code text, p_parent_code text
CREATE OR REPLACE FUNCTION public.validate_runtime_child_release_inheritance_v1(p_child_code text, p_parent_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare c record; p record; v_parent_meta_hash text; v_parent_rule_hash text; v_missing int; v_extra int; v_hash_match boolean;
begin
 select * into c from public.grammar_runtime_releases where code=p_child_code; select * into p from public.grammar_runtime_releases where code=p_parent_code;
 if c.id is null or p.id is null then return jsonb_build_object('status','release_not_found','child',p_child_code,'parent',p_parent_code); end if;
 v_parent_meta_hash:=md5(p.metadata::text); v_parent_rule_hash:=public.runtime_release_rule_membership_hash_v1(p_parent_code);
 select count(*) into v_missing from public.grammar_runtime_release_rules pr where pr.release_id=p.id and not exists(select 1 from public.grammar_runtime_release_rules cr where cr.release_id=c.id and cr.rule_id=pr.rule_id and cr.manifest_id=pr.manifest_id and cr.compiled_hash=pr.compiled_hash and cr.is_enabled=pr.is_enabled);
 select count(*) into v_extra from public.grammar_runtime_release_rules cr where cr.release_id=c.id and not exists(select 1 from public.grammar_runtime_release_rules pr where pr.release_id=p.id and pr.rule_id=cr.rule_id);
 v_hash_match:=coalesce(c.metadata#>>'{inheritance,parent_metadata_hash}','')=v_parent_meta_hash and coalesce(c.metadata#>>'{inheritance,parent_rule_membership_hash}','')=v_parent_rule_hash;
 return jsonb_build_object('version','runtime-child-release-inheritance-validation-v1','status',case when v_missing=0 and v_extra=0 and v_hash_match then 'pass' else 'fail' end,'child',p_child_code,'parent',p_parent_code,'missing_parent_rules',v_missing,'extra_child_rules',v_extra,'parent_metadata_hash_match',coalesce(c.metadata#>>'{inheritance,parent_metadata_hash}','')=v_parent_meta_hash,'parent_rule_membership_hash_match',coalesce(c.metadata#>>'{inheritance,parent_rule_membership_hash}','')=v_parent_rule_hash,'exact_rule_membership',v_missing=0 and v_extra=0,'valid',v_missing=0 and v_extra=0 and v_hash_match);
end;
$function$
