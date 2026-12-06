-- live definition (pg_get_functiondef), overloads: 1

-- args: p_parent_code text, p_child_code text, p_engine_version text, p_purpose text, p_next_layer text, p_metadata_overrides jsonb
CREATE OR REPLACE FUNCTION public.create_runtime_child_release_v1(p_parent_code text, p_child_code text, p_engine_version text, p_purpose text, p_next_layer text, p_metadata_overrides jsonb DEFAULT '{}'::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare p record; v_id uuid; v_meta jsonb; v_parent_meta_hash text; v_parent_rule_hash text; v_rule_count int; v_manifest_count int;
begin
 select * into p from public.grammar_runtime_releases where code=p_parent_code;
 if p.id is null then raise exception 'Parent release % not found',p_parent_code; end if;
 if p.status<>'shadow' then raise exception 'Parent release % must be shadow, got %',p_parent_code,p.status; end if;
 if exists(select 1 from public.grammar_runtime_releases where code=p_child_code) then raise exception 'Child release % already exists',p_child_code; end if;
 v_parent_meta_hash:=md5(p.metadata::text); v_parent_rule_hash:=public.runtime_release_rule_membership_hash_v1(p_parent_code);
 v_meta:=p.metadata||coalesce(p_metadata_overrides,'{}'::jsonb)||jsonb_build_object('purpose',p_purpose,'next_layer',p_next_layer,'parent_release',p_parent_code,'release_inheritance_contract','runtime-child-release-v1','inheritance',jsonb_build_object('parent_metadata_hash',v_parent_meta_hash,'parent_rule_membership_hash',v_parent_rule_hash,'metadata_mode','parent_snapshot_plus_overrides','rule_membership_mode','exact_copy'));
 insert into public.grammar_runtime_releases(code,ir_version,compiler_version,engine_version,lexical_snapshot,external_parser_version,status,manifest_count,rule_count,checksum,metadata)
 values(p_child_code,p.ir_version,p.compiler_version,p_engine_version,p.lexical_snapshot,p.external_parser_version,'build',p.manifest_count,p.rule_count,md5(coalesce(p.checksum,'')||'|'||p_child_code||'|'||p_engine_version||'|'||v_meta::text),v_meta) returning id into v_id;
 insert into public.grammar_runtime_release_rules(release_id,rule_id,manifest_id,compile_role,compiled_hash,is_enabled,metadata)
 select v_id,rule_id,manifest_id,compile_role,compiled_hash,is_enabled,metadata from public.grammar_runtime_release_rules where release_id=p.id;
 select count(*)::int,count(distinct manifest_id)::int into v_rule_count,v_manifest_count from public.grammar_runtime_release_rules where release_id=v_id;
 update public.grammar_runtime_releases set rule_count=v_rule_count,manifest_count=v_manifest_count,metadata=metadata||jsonb_build_object('child_only_rules',0,'rules_active',false) where id=v_id;
 return v_id;
end;
$function$
