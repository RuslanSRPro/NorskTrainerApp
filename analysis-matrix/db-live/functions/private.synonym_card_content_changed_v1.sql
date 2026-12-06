-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.synonym_card_content_changed_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_synonym_queue_v2 (02.11.2026): registration only. The change checks and the set of affected entities
-- (card + expressions of the card) are unchanged; the loop over candidates (pairs -> needs_manual_review,
-- refresh queue) runs in public.synonym_refresh_drain_v1 via private.synonym_card_change_apply_v1.
DECLARE ids uuid[]:='{}'; r record; oldj jsonb;newj jsonb;lid uuid;
BEGIN
 oldj:=CASE WHEN TG_OP<>'INSERT' THEN to_jsonb(OLD) ELSE '{}'::jsonb END;
 newj:=CASE WHEN TG_OP<>'DELETE' THEN to_jsonb(NEW) ELSE '{}'::jsonb END;
 IF TG_TABLE_NAME='lexemes' AND TG_OP='UPDATE' AND
  (oldj->'lemma',oldj->'pos',oldj->'verification_status',oldj->'dictionary_status',oldj->'translation_ua',oldj->'translation_en')
  IS NOT DISTINCT FROM
  (newj->'lemma',newj->'pos',newj->'verification_status',newj->'dictionary_status',newj->'translation_ua',newj->'translation_en') THEN RETURN NULL;END IF;
 IF TG_OP='UPDATE' AND TG_TABLE_NAME<>'lexemes' AND (oldj-'updated_at')=(newj-'updated_at') THEN RETURN NULL;END IF;
 IF TG_TABLE_NAME='lexemes' THEN ids:=ARRAY[coalesce(newj->>'id',oldj->>'id')::uuid];
 ELSE
  ids:=array_remove(ARRAY[(oldj->>'lexeme_id')::uuid,(newj->>'lexeme_id')::uuid,
   (oldj->>'expression_id')::uuid,(newj->>'expression_id')::uuid],NULL);
 END IF;
 SELECT ids||coalesce(array_agg(x.id),'{}'::uuid[]) INTO ids FROM public.expression_catalog x WHERE x.lexeme_id=ANY(ids);
 INSERT INTO private.synonym_card_change_queue_v1(entity_id)
 SELECT DISTINCT x FROM unnest(ids) x WHERE x IS NOT NULL;
 RETURN NULL;
END 
$function$
