-- live definition (pg_get_functiondef), overloads: 1

-- args: p_candidate uuid, p_job uuid, p_reason text, p_force boolean
CREATE OR REPLACE FUNCTION public.d10_synonym_enqueue_refresh_v1(p_candidate uuid, p_job uuid, p_reason text, p_force boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_synonym_refresh_rules_v1 (02.11.2026): the refresh rule decides pending or skipped (private.synonym_refresh_rule_v1);
-- existing pairs are always rechecked; skipped rows are not retried and are not errors.
DECLARE v_status text; v_reason text;
BEGIN
 SELECT r.status, r.reason INTO v_status, v_reason FROM private.synonym_refresh_rule_v1(p_candidate) r;
 v_status := coalesce(v_status, 'pending');
 INSERT INTO private.synonym_refresh_queue_v1 AS q(candidate_id,job_id,reason,force_ai,status,last_error,finished_at)
 VALUES(p_candidate,p_job,p_reason,p_force,v_status,v_reason,CASE WHEN v_status='skipped' THEN now() END)
 ON CONFLICT(candidate_id) DO UPDATE SET job_id=coalesce(EXCLUDED.job_id,q.job_id),reason=EXCLUDED.reason,
 force_ai=q.force_ai OR EXCLUDED.force_ai,status=EXCLUDED.status,attempts=0,next_attempt_at=now(),requested_at=now(),
 finished_at=EXCLUDED.finished_at,last_error=EXCLUDED.last_error;
END
$function$
