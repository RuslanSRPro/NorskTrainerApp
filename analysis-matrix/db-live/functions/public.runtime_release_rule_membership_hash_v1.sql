-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.runtime_release_rule_membership_hash_v1(p_release_code text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select md5(coalesce(string_agg(rr.rule_id::text||':'||rr.manifest_id::text||':'||rr.compiled_hash||':'||rr.is_enabled::text,'|' order by rr.rule_id::text),'') )
from public.grammar_runtime_releases r left join public.grammar_runtime_release_rules rr on rr.release_id=r.id where r.code=p_release_code group by r.id;
$function$
