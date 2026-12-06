-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_event_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 IF TG_OP='INSERT' THEN
  INSERT INTO private.synonym_pair_events_v1(pair_id,event,after_row) VALUES(NEW.id,'created',to_jsonb(NEW)-'history');
 ELSIF (OLD.snapshot_hash,OLD.status,OLD.decision,OLD.verification_evidence,OLD.force_recheck)
   IS DISTINCT FROM (NEW.snapshot_hash,NEW.status,NEW.decision,NEW.verification_evidence,NEW.force_recheck) THEN
  INSERT INTO private.synonym_pair_events_v1(pair_id,event,before_row,after_row)
  VALUES(NEW.id,CASE WHEN OLD.snapshot_hash IS DISTINCT FROM NEW.snapshot_hash THEN 'input_changed'
    WHEN NEW.force_recheck AND NOT OLD.force_recheck THEN 'forced'
    WHEN NEW.status='done' THEN 'decision' ELSE 'transition' END,to_jsonb(OLD)-'history',to_jsonb(NEW)-'history');
 END IF;
 RETURN NEW;
END $function$
