-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_mwe_family text
CREATE OR REPLACE FUNCTION public.runtime_multiword_inventory_v1(p_release_code text, p_mwe_family text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select coalesce(jsonb_agg(jsonb_build_object(
 'mwe_code',f.mwe_code,'mwe_family',f.mwe_family,'match_mode',f.match_mode,'normalized_tokens',to_jsonb(f.normalized_tokens),
 'first_token',f.first_token,'token_count',f.token_count,'head_offset',f.head_offset,'head_lemma',f.head_lemma,
 'function_class',f.function_class,'resolution_policy',f.resolution_policy,'conditions',f.conditions,'payload',f.payload,'provenance',f.provenance
) order by f.mwe_family,f.mwe_code),'[]'::jsonb)
from public.grammar_runtime_multiword_facts_v1 f join public.grammar_runtime_releases r on r.id=f.release_id
where r.code=p_release_code and f.is_enabled and (p_mwe_family is null or f.mwe_family=p_mwe_family);
$function$
