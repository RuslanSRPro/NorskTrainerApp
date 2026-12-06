-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_coverage_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
 SELECT jsonb_build_object('as_of',now(),'mass_enabled',(SELECT enabled FROM public.synonym_bm_config_v1 WHERE singleton),
 'collection',(SELECT coalesce(jsonb_agg(x),'[]'::jsonb) FROM (
   SELECT entity_type,status,reason,count(*) count FROM private.synonym_collection_state_v1 GROUP BY 1,2,3)x),
 'pairs',(SELECT jsonb_agg(x) FROM (SELECT status,decision,count(*) count FROM public.synonym_pair_v1 GROUP BY 1,2)x),
 'refresh_queue',(SELECT jsonb_agg(x) FROM (SELECT status,count(*) count FROM private.synonym_refresh_queue_v1 GROUP BY 1)x),
 'human_reviews',(SELECT count(*) FROM private.synonym_human_reviews_v1),
 'note','Collection success measures this extractor, not all Norwegian synonyms')
$function$
