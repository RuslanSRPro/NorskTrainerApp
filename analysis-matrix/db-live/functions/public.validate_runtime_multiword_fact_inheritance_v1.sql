-- live definition (pg_get_functiondef), overloads: 1

-- args: p_child_code text, p_parent_code text
CREATE OR REPLACE FUNCTION public.validate_runtime_multiword_fact_inheritance_v1(p_child_code text, p_parent_code text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with p as (select id from public.grammar_runtime_releases where code=p_parent_code), c as (select id from public.grammar_runtime_releases where code=p_child_code),
miss as (
 select mwe_code,mwe_family,match_mode,normalized_tokens,first_token,token_count,head_offset,head_lemma,function_class,resolution_policy,conditions,payload,provenance,is_enabled
 from public.grammar_runtime_multiword_facts_v1,p where release_id=p.id
 except
 select mwe_code,mwe_family,match_mode,normalized_tokens,first_token,token_count,head_offset,head_lemma,function_class,resolution_policy,conditions,payload,provenance,is_enabled
 from public.grammar_runtime_multiword_facts_v1,c where release_id=c.id
)
select jsonb_build_object('version','runtime-multiword-fact-inheritance-validation-v1','parent',p_parent_code,'child',p_child_code,
 'parent_count',(select count(*) from public.grammar_runtime_multiword_facts_v1,p where release_id=p.id),
 'child_count',(select count(*) from public.grammar_runtime_multiword_facts_v1,c where release_id=c.id),
 'missing_count',(select count(*) from miss),'valid',not exists(select 1 from miss));
$function$
