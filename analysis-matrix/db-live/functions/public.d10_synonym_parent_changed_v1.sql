-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_parent_changed_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 IF OLD.status='done' AND (NEW.status<>'done' OR NEW.decision IS DISTINCT FROM OLD.decision
    OR NEW.snapshot_hash IS DISTINCT FROM OLD.snapshot_hash) THEN
  UPDATE public.synonym_candidate_queue c SET source_active=false,updated_at=now()
  WHERE c.source_active AND c.source_sense_anchor LIKE 'sib:%'
    AND c.verification_evidence->'parent_pairs' @> jsonb_build_array(NEW.id);
 END IF;
 RETURN NEW;
END $function$
