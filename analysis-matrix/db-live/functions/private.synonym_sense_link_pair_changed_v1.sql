-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.synonym_sense_link_pair_changed_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 IF TG_OP='UPDATE' AND
  (OLD.status,OLD.decision,OLD.published,OLD.snapshot,OLD.verification_evidence,OLD.verifier_version,OLD.verified_at,
   OLD.source_entity_type,OLD.source_entity_id,OLD.target_entity_type,OLD.target_entity_id)
  IS NOT DISTINCT FROM
  (NEW.status,NEW.decision,NEW.published,NEW.snapshot,NEW.verification_evidence,NEW.verifier_version,NEW.verified_at,
   NEW.source_entity_type,NEW.source_entity_id,NEW.target_entity_type,NEW.target_entity_id) THEN RETURN NULL; END IF;
 IF TG_OP='DELETE' THEN
  PERFORM public.d10_synonym_publish_link_v1(OLD.source_entity_type,OLD.source_entity_id,OLD.target_entity_type,OLD.target_entity_id);
 END IF;
 IF TG_OP<>'INSERT' THEN
  PERFORM public.d10_refresh_synonym_sense_family_v1(OLD.source_entity_type,OLD.source_entity_id,OLD.target_entity_type,OLD.target_entity_id);
 END IF;
 IF TG_OP='INSERT' OR (TG_OP='UPDATE' AND (NEW.source_entity_type,NEW.source_entity_id,NEW.target_entity_type,NEW.target_entity_id)
   IS DISTINCT FROM (OLD.source_entity_type,OLD.source_entity_id,OLD.target_entity_type,OLD.target_entity_id)) THEN
  PERFORM public.d10_refresh_synonym_sense_family_v1(NEW.source_entity_type,NEW.source_entity_id,NEW.target_entity_type,NEW.target_entity_id);
 END IF;
 RETURN NULL;
END $function$
