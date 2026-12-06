-- live definition (pg_get_functiondef), overloads: 1

-- args: p_candidate_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_synonym_rerun_v1(p_candidate_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_reset integer;
  v_dispatch jsonb;
BEGIN
  IF coalesce(cardinality(p_candidate_ids), 0) = 0 THEN
    RETURN jsonb_build_object('ok', true, 'reset', 0);
  END IF;
  IF cardinality(p_candidate_ids) > 1000 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'TOO_MANY_CANDIDATES');
  END IF;
  UPDATE public.synonym_candidate_queue c
  SET dispatch_status = 'pending', stage1_status = 'candidate', child_job_id = NULL,
      target_entity_ids = '[]'::jsonb, updated_at = now(),
      verification_evidence = (coalesce(c.verification_evidence,'{}'::jsonb)-'stage2_job'-'stage2_unfinished'-'stage2_unfinished_at'-'stage2_unfinished_reason') || jsonb_build_object('rerun',
        jsonb_build_object('at', now(), 'was', c.dispatch_status, 'child_job_id', c.child_job_id))
  WHERE c.id = ANY (p_candidate_ids) AND c.origin_depth = 0
    AND (c.dispatch_status = 'not_dispatchable'
      OR (c.dispatch_status IN ('enrichment_done', 'skipped_ready') AND c.target_entity_ids = '[]'::jsonb));
  GET DIAGNOSTICS v_reset = ROW_COUNT;
  IF v_reset = 0 THEN
    RETURN jsonb_build_object('ok', true, 'reset', 0);
  END IF;
  v_dispatch := public.d10_synonym_dispatch_v1(NULL);
  RETURN jsonb_build_object('ok', true, 'reset', v_reset, 'dispatch', v_dispatch);
END
$function$
