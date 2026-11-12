-- live definition (pg_get_functiondef), overloads: 2

-- args: p_child_code text
CREATE OR REPLACE FUNCTION public.validate_runtime_materialized_fact_inheritance_v1(p_child_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare p_parent text;
begin
  select metadata->>'parent_release' into p_parent from public.grammar_runtime_releases where code=p_child_code;
  if p_parent is null then return jsonb_build_object('valid',false,'status','parent_release_missing','child',p_child_code); end if;
  return public.validate_runtime_materialized_fact_inheritance_v1(p_child_code,p_parent);
end;
$function$

-- args: p_child_code text, p_parent_code text
CREATE OR REPLACE FUNCTION public.validate_runtime_materialized_fact_inheritance_v1(p_child_code text, p_parent_code text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with p as (select id from public.grammar_runtime_releases where code=p_parent_code), c as (select id from public.grammar_runtime_releases where code=p_child_code),
po as (select overlay_type,normalized_surface,lexical_class_code,pos,payload,provenance,is_enabled from public.grammar_runtime_lexical_overlays_v1 where release_id=(select id from p)),
co as (select overlay_type,normalized_surface,lexical_class_code,pos,payload,provenance,is_enabled from public.grammar_runtime_lexical_overlays_v1 where release_id=(select id from c)),
pd as (select fact_type,fact_key,source_kind,provenance,is_enabled from public.grammar_runtime_release_dependency_facts_v1 where release_id=(select id from p)),
cd as (select fact_type,fact_key,source_kind,provenance,is_enabled from public.grammar_runtime_release_dependency_facts_v1 where release_id=(select id from c))
select jsonb_build_object('version','runtime-materialized-fact-inheritance-validation-v1','parent',p_parent_code,'child',p_child_code,
 'parent_overlay_count',(select count(*) from po),'child_overlay_count',(select count(*) from co),
 'parent_dependency_count',(select count(*) from pd),'child_dependency_count',(select count(*) from cd),
 'missing_overlays',(select count(*) from (select * from po except select * from co) x),
 'missing_dependencies',(select count(*) from (select * from pd except select * from cd) x),
 'valid',not exists(select 1 from (select * from po except select * from co) x) and not exists(select 1 from (select * from pd except select * from cd) x));
$function$
