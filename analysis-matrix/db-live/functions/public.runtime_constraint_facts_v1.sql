-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_fact_family text, p_subject_type text, p_subject_key text, p_relation text, p_object_type text, p_object_key text
CREATE OR REPLACE FUNCTION public.runtime_constraint_facts_v1(p_release_code text, p_fact_family text, p_subject_type text, p_subject_key text, p_relation text DEFAULT NULL::text, p_object_type text DEFAULT NULL::text, p_object_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select coalesce(jsonb_agg(jsonb_build_object('constraint_code',f.constraint_code,'fact_family',f.fact_family,'subject_type',f.subject_type,'subject_key',f.subject_key,'relation',f.relation,'object_type',f.object_type,'object_key',f.object_key,'polarity',f.polarity,'strength',f.strength,'conditions',f.conditions,'payload',f.payload,'provenance',f.provenance) order by f.constraint_code),'[]'::jsonb)
from public.grammar_runtime_constraint_facts_v1 f join public.grammar_runtime_releases r on r.id=f.release_id
where r.code=p_release_code and f.is_enabled and f.fact_family=p_fact_family and f.subject_type=p_subject_type and f.subject_key=p_subject_key
 and (p_relation is null or f.relation=p_relation) and (p_object_type is null or f.object_type=p_object_type) and (p_object_key is null or f.object_key=p_object_key);
$function$
