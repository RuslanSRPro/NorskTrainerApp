-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.runtime_release_lexical_class_codes_v2(p_release_code text)
 RETURNS TABLE(class_code text, relevance_sources text[])
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with rel as (select id from public.grammar_runtime_releases where code=p_release_code), refs as (
 select distinct t.trigger_key class_code,'trigger'::text relevance_source from rel join public.grammar_runtime_release_rules rr on rr.release_id=rel.id and rr.is_enabled join public.grammar_rule_triggers t on t.rule_id=rr.rule_id and t.is_active and t.trigger_type='lexical_class'
 union all
 select distinct f.fact_key,'dependency_snapshot'::text from rel join public.grammar_runtime_release_dependency_facts_v1 f on f.release_id=rel.id and f.is_enabled and f.fact_type='lexical_class_dependency'
)
select class_code,array_agg(distinct relevance_source order by relevance_source)::text[] from refs group by class_code order by class_code;
$function$
