-- live definition (pg_get_functiondef), overloads: 1

-- args: p_candidate_ids uuid[], p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_synonym_rerun_by_analysis_v1(p_candidate_ids uuid[], p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_owner uuid; v_n integer;
BEGIN
  IF coalesce(cardinality(p_candidate_ids), 0) = 0 THEN RETURN jsonb_build_object('ok', true, 'marked', 0); END IF;
  IF cardinality(p_candidate_ids) > 1000 THEN RETURN jsonb_build_object('ok', false, 'error', 'TOO_MANY_CANDIDATES'); END IF;
  SELECT j.user_id INTO v_owner FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role'
     AND v_owner IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'JOB_NOT_OWNED';
  END IF;
  UPDATE public.synonym_candidate_queue c SET verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb)
      || jsonb_build_object('manual_rerun_job', p_job_id, 'manual_rerun_at', now()), updated_at = now()
  WHERE c.id = ANY (p_candidate_ids) AND c.origin_depth = 0
    AND (c.dispatch_status = 'not_dispatchable'
      OR (c.dispatch_status IN ('enrichment_done', 'skipped_ready') AND c.target_entity_ids = '[]'::jsonb));
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'marked', v_n, 'job_id', p_job_id);
END $function$
