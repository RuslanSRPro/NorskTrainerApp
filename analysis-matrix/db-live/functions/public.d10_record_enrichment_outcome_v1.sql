-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_chain text, p_item_id uuid, p_status text, p_outcome_code text, p_error text, p_evidence jsonb, p_retry_after_seconds integer
CREATE OR REPLACE FUNCTION public.d10_record_enrichment_outcome_v1(p_job_id uuid, p_chain text, p_item_id uuid, p_status text, p_outcome_code text DEFAULT NULL::text, p_error text DEFAULT NULL::text, p_evidence jsonb DEFAULT '{}'::jsonb, p_retry_after_seconds integer DEFAULT NULL::integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
  IF p_job_id IS NULL OR p_item_id IS NULL
     OR p_status NOT IN ('done','no_data','retry','failed')
     OR (p_retry_after_seconds IS NOT NULL AND p_retry_after_seconds NOT BETWEEN 1 AND 86400)
     OR NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items i
       WHERE i.id=p_item_id AND i.job_id=p_job_id) THEN
    RAISE EXCEPTION 'INVALID_ENRICHMENT_OUTCOME';
  END IF;

  UPDATE private.d10_job_enrichment_item_state_v1 state
  SET status=p_status,
      attempt_count=state.attempt_count + CASE WHEN p_status IN ('retry','failed') THEN 1 ELSE 0 END,
      finished_at=CASE WHEN p_status IN ('done','no_data','failed') THEN clock_timestamp() ELSE NULL END,
      next_retry_at=CASE WHEN p_status='retry' THEN
        clock_timestamp()+make_interval(secs=>coalesce(p_retry_after_seconds,30)) ELSE NULL END,
      outcome_code=nullif(btrim(p_outcome_code),''),
      last_error=nullif(left(coalesce(p_error,''),2000),''),
      -- D10_attempt_history_v1 (12.11.2026): a retry / failed outcome is appended to attempt_history (last 5);
      -- the history survives the next claim and the final outcome, so the cause of a repeat stays visible.
      result_evidence=coalesce(p_evidence,'{}'::jsonb) || CASE
        WHEN p_status IN ('retry','failed') THEN jsonb_build_object('attempt_history',
          private.d10_attempt_history_push_v1(state.result_evidence->'attempt_history',
            jsonb_build_object('at', clock_timestamp(), 'status', p_status,
              'code', nullif(btrim(p_outcome_code),''), 'error', left(p_error, 300))))
        WHEN state.result_evidence ? 'attempt_history' THEN
          jsonb_build_object('attempt_history', state.result_evidence->'attempt_history')
        ELSE '{}'::jsonb END,
      updated_at=clock_timestamp()
  WHERE state.job_id=p_job_id AND state.chain=p_chain AND state.item_id=p_item_id;

  IF NOT FOUND THEN RAISE EXCEPTION 'ENRICHMENT_OUTCOME_WITHOUT_CLAIM'; END IF;
END;
$function$
