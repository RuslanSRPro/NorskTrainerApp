-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_collection_event_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 INSERT INTO private.synonym_collection_events_v1(entity_type,entity_id,job_id,status,reason,checked_at,evidence)
 VALUES(NEW.entity_type,NEW.entity_id,NEW.job_id,NEW.status,NEW.reason,NEW.checked_at,
 jsonb_build_object('pipeline_version',(SELECT pipeline_version FROM public.synonym_pipeline_config WHERE singleton),
 'collector_version','lifecycle-v2',
 'source',CASE WHEN NEW.entity_type='lexeme' THEN 'Bokmaalsordboka' ELSE 'NAOB' END,
 'collection',CASE WHEN NEW.entity_type='lexeme' THEN
   (SELECT to_jsonb(w) FROM public.synonym_bm_word_v1 w WHERE lexeme_id=NEW.entity_id) ELSE NULL END,
 'source_evidence',CASE WHEN NEW.entity_type='lexeme' THEN
 (SELECT jsonb_agg(jsonb_build_object('article_id',k.article_id,'updated_at',k.updated_at,
   'payload_hash',md5(k.payload::text),'definitions',public.d10_ordbokene_explanations_v1(k.payload)))
  FROM public.ordbokene_article_cache k WHERE lower(k.dictionary_code)='bm'
   AND k.article_id=ANY(public.d10_lexeme_article_ids_v1(NEW.entity_id)))
 ELSE (SELECT jsonb_agg(jsonb_build_object('gloss_id',g.id,'slug',g.naob_slug,'anchor',g.anchor_id,
   'type',g.gloss_type,'text',g.gloss_text,'context',g.context_label,'extractor_version',g.extractor_version))
  FROM public.naob_expression_glosses g JOIN public.expression_catalog x ON x.id=NEW.entity_id AND x.normalized_key=g.normalized_key) END,
 'active_candidates',(SELECT count(*) FROM public.synonym_candidate_queue c WHERE c.source_active
   AND c.source_entity_type=NEW.entity_type AND c.source_entity_id=NEW.entity_id)));
 RETURN NEW;
END $function$
