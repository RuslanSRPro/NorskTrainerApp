-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_candidate_changed_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 IF TG_OP='UPDATE' AND NOT NEW.source_active AND OLD.source_active THEN
  UPDATE public.synonym_pair_v1 SET status='superseded',published=false,lease_token=NULL,lease_until=NULL,updated_at=now()
  WHERE candidate_id=NEW.id AND status<>'superseded';
 END IF;
 IF NEW.source_active AND NEW.dispatch_status IN ('enrichment_done','skipped_ready') THEN
  IF TG_OP='INSERT' OR (NEW.naob_gloss,NEW.context_label,NEW.expected_pos,NEW.source_active,NEW.dispatch_status,NEW.target_entity_ids)
   IS DISTINCT FROM (OLD.naob_gloss,OLD.context_label,OLD.expected_pos,OLD.source_active,OLD.dispatch_status,OLD.target_entity_ids) THEN
    PERFORM public.d10_synonym_enqueue_refresh_v1(NEW.id,NEW.source_job_id,'candidate_changed');
  END IF;
 END IF;
 RETURN NEW;
END $function$
