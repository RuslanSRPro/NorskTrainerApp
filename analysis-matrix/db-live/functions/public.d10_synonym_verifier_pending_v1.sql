-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_verifier_pending_v1()
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT (SELECT count(*)::integer FROM public.synonym_pair_v1 p
          WHERE p.status = 'queued'
             OR (p.status = 'retry_wait' AND coalesce(p.next_attempt_at, now()) <= now())
             OR (p.status = 'processing' AND p.lease_until <= now()))
       + (SELECT count(*)::integer FROM public.synonym_expression_resolution_v1 r
          WHERE r.status IN ('queued', 'parent_needed', 'word_ready')
             OR (r.status = 'retry_wait' AND coalesce(r.next_attempt_at, now()) <= now())
             OR (r.status = 'processing' AND r.lease_until <= now())
             OR (r.status = 'parent_waiting' AND (r.parent_job_id IS NULL OR EXISTS (
                  SELECT 1 FROM public.lexeme_processing_jobs j WHERE j.id = r.parent_job_id
                    AND j.status IN ('completed', 'needs_manual_review', 'failed', 'cancelled')))))
       -- D10_synonym_stable_v1 (02.11.2026): translation fits (card+sense) waiting for evaluation
       + (SELECT count(*)::integer FROM private.synonym_sense_fit_v1 f
          WHERE f.status = 'queued' OR (f.status = 'processing' AND f.lease_until <= now()))
       ;
$function$
