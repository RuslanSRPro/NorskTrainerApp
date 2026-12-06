-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.d10_synonym_drain_refresh_v1(p_limit integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE r record; v jsonb; n integer:=0; errors integer:=0; v_back uuid[];
BEGIN
 -- D10_synonym_refresh_rules_v1 (02.11.2026): candidates left 'in_child_job' after their child job finished are
 -- repaired and queued; rejected candidates skipped as 'waiting_target_ready' go back to the dispatcher when the target became ready.
 PERFORM private.synonym_repair_stale_child_v1(50);
 -- a rejected candidate whose target became ready goes back to the dispatcher (existing d10_synonym_rerun_v1:
 -- not_dispatchable -> pending, then dispatch resolves the targets); its queue row is closed as done
 SELECT array_agg(w.candidate_id) INTO v_back
 FROM (SELECT s.candidate_id FROM private.synonym_refresh_queue_v1 s
       WHERE s.status='skipped' AND s.last_error='waiting_target_ready'
       ORDER BY s.requested_at LIMIT 100) w
 WHERE (SELECT x.status FROM private.synonym_refresh_rule_v1(w.candidate_id) x)='pending';
 IF v_back IS NOT NULL THEN
  UPDATE private.synonym_refresh_queue_v1 SET status='done',finished_at=now(),last_error='returned_to_dispatch'
  WHERE candidate_id=ANY(v_back);
  PERFORM public.d10_synonym_rerun_v1(v_back);
 END IF;
 FOR r IN SELECT q.* FROM private.synonym_refresh_queue_v1 q
  WHERE status='pending' AND next_attempt_at<=now()
  ORDER BY requested_at,candidate_id LIMIT least(greatest(p_limit,1),200) FOR UPDATE SKIP LOCKED
 LOOP
  BEGIN
   IF r.force_ai THEN
    UPDATE public.synonym_pair_v1 SET force_recheck=true WHERE candidate_id=r.candidate_id AND status<>'superseded';
   END IF;
   v:=public.d10_synonym_prepare_candidate_v1(r.candidate_id,false);
   IF coalesce(v->>'ok','false')<>'true' THEN RAISE EXCEPTION 'PREPARE_FAILED: %',v; END IF;
   -- Targets still being enriched are retried by their child completion, not called successful.
   IF v->>'skipped'='not_ready' THEN
    UPDATE private.synonym_refresh_queue_v1 SET attempts=attempts+1,next_attempt_at=now()+interval '5 minutes',
     status=CASE WHEN attempts>=11 THEN 'failed' ELSE 'pending' END,last_error='target_not_ready'
     WHERE candidate_id=r.candidate_id;
   ELSE
    UPDATE private.synonym_refresh_queue_v1 SET status='done',force_ai=false,finished_at=now(),last_error=NULL WHERE candidate_id=r.candidate_id;
    n:=n+1;
   END IF;
  EXCEPTION WHEN OTHERS THEN
   UPDATE private.synonym_refresh_queue_v1 SET attempts=attempts+1,
    status=CASE WHEN attempts>=2 THEN 'failed' ELSE 'pending' END,
    next_attempt_at=now()+interval '5 minutes',last_error=left(SQLERRM,500) WHERE candidate_id=r.candidate_id;
   errors:=errors+1;
  END;
 END LOOP;
 RETURN jsonb_build_object('processed',n,'errors',errors);
END $function$
