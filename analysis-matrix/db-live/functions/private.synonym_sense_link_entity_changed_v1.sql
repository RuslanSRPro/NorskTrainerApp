-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.synonym_sense_link_entity_changed_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE r record;ids uuid[];entity uuid;
BEGIN
 entity:=CASE WHEN TG_OP='DELETE' THEN OLD.id ELSE NEW.id END;
 IF TG_TABLE_NAME='lexemes' THEN
  IF TG_OP='UPDATE' AND (OLD.lemma,OLD.pos,OLD.dictionary_status) IS NOT DISTINCT FROM (NEW.lemma,NEW.pos,NEW.dictionary_status) THEN RETURN NULL;END IF;
  SELECT ARRAY[entity]||coalesce(array_agg(x.id),'{}'::uuid[]) INTO ids FROM public.expression_catalog x WHERE x.lexeme_id=entity;
 ELSE
  IF TG_OP='UPDATE' AND (OLD.lemma,OLD.lexeme_id) IS NOT DISTINCT FROM (NEW.lemma,NEW.lexeme_id) THEN RETURN NULL;END IF;
  ids:=ARRAY[entity];
 END IF;
 FOR r IN SELECT DISTINCT p.source_entity_type at,p.source_entity_id ai,p.target_entity_type bt,p.target_entity_id bi
  FROM public.synonym_pair_v1 p WHERE p.source_entity_id=ANY(ids) OR p.target_entity_id=ANY(ids)
 LOOP
   PERFORM public.d10_synonym_publish_link_v1(r.at,r.ai,r.bt,r.bi);
   PERFORM public.d10_refresh_synonym_sense_family_v1(r.at,r.ai,r.bt,r.bi);
  END LOOP;
 RETURN NULL;
END $function$
