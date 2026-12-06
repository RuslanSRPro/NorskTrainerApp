-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.grammar_source_graph_semantic_hash_v1()
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select encode(extensions.digest(convert_to(coalesce(string_agg(
 id::text||'|'||coalesce(source_id::text,'')||'|'||coalesce(topic_id::text,'')||'|'||coalesce(source_section,'')||'|'||coalesce(knowledge_type,'')||'|'||
 coalesce(title,'')||'|'||coalesce(statement,'')||'|'||coalesce(source_excerpt,'')||'|'||coalesce(extracted_payload::text,'')||'|'||coalesce(digital_model::text,'')||'|'||coalesce(execution_contract::text,''),E'\\n' order by id::text),''),'UTF8'),'sha256'),'hex')
from public.grammar_knowledge_candidates;$function$
