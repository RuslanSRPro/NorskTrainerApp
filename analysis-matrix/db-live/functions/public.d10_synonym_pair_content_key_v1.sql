-- live definition (pg_get_functiondef), overloads: 1

-- args: p_snapshot jsonb, p_target_entity_id uuid, p_article_key text
CREATE OR REPLACE FUNCTION public.d10_synonym_pair_content_key_v1(p_snapshot jsonb, p_target_entity_id uuid, p_article_key text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT md5(jsonb_build_object('contract','synonym-evidence-v2',
  'source',p_snapshot->'source','target',p_snapshot->'target',
  'target_id',p_target_entity_id,'article',p_article_key,
  'verification_contract',p_snapshot->'verification_contract',
  'pipeline_version',p_snapshot->'candidate'->'pipeline_version')::text)
$function$
