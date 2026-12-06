-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_chain text, p_item_ids uuid[], p_stale_seconds integer
CREATE OR REPLACE FUNCTION public.d10_claim_enrichment_residue_v1(p_job_id uuid, p_chain text, p_item_ids uuid[], p_stale_seconds integer DEFAULT 180)
 RETURNS TABLE(item_id uuid)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
#variable_conflict use_column
BEGIN
  IF p_job_id IS NULL OR nullif(btrim(p_chain),'') IS NULL
     OR p_item_ids IS NULL OR cardinality(p_item_ids) > 30
     OR array_position(p_item_ids,NULL) IS NOT NULL
     OR p_stale_seconds NOT BETWEEN 60 AND 3600 THEN
    RAISE EXCEPTION 'INVALID_ENRICHMENT_RESIDUE_CLAIM';
  END IF;

  -- A worker that died before recording an outcome leaves `processing` behind.
  -- Count that execution as an attempt before making it claimable again.
  UPDATE private.d10_job_enrichment_item_state_v1 state
  SET attempt_count=state.attempt_count+1,
      status=CASE WHEN state.attempt_count+1>=3 THEN 'failed' ELSE 'retry' END,
      finished_at=CASE WHEN state.attempt_count+1>=3 THEN clock_timestamp() ELSE NULL END,
      next_retry_at=CASE WHEN state.attempt_count+1>=3 THEN NULL ELSE clock_timestamp() END,
      outcome_code=CASE WHEN state.attempt_count+1>=3 THEN 'stale_processing_exhausted' ELSE 'stale_processing_recovered' END,
      last_error='worker ended before recording an enrichment outcome',
      -- D10_attempt_history_v1 (12.11.2026): the recovered stale attempt is kept in attempt_history (last 5).
      result_evidence=state.result_evidence || jsonb_build_object('attempt_history',
        private.d10_attempt_history_push_v1(state.result_evidence->'attempt_history',
          jsonb_build_object('at', clock_timestamp(),
            'status', CASE WHEN state.attempt_count+1>=3 THEN 'failed' ELSE 'retry' END,
            'code', CASE WHEN state.attempt_count+1>=3 THEN 'stale_processing_exhausted' ELSE 'stale_processing_recovered' END,
            'error', 'worker ended before recording an enrichment outcome'))),
      updated_at=clock_timestamp()
  WHERE state.job_id=p_job_id AND state.chain=p_chain
    AND state.item_id=ANY(p_item_ids) AND state.status='processing'
    AND coalesce(state.started_at,'-infinity'::timestamptz)
      <=clock_timestamp()-make_interval(secs=>p_stale_seconds);

  UPDATE private.d10_job_enrichment_item_state_v1 state
  SET status='failed',finished_at=clock_timestamp(),next_retry_at=NULL,
      outcome_code=coalesce(state.outcome_code,'retry_exhausted'),
      last_error=coalesce(state.last_error,'retry attempts exhausted'),
      updated_at=clock_timestamp()
  WHERE state.job_id=p_job_id AND state.chain=p_chain
    AND state.item_id=ANY(p_item_ids) AND state.status='retry'
    AND state.attempt_count>=3;

  RETURN QUERY
  WITH requested AS MATERIALIZED (
    SELECT DISTINCT requested_id AS item_id
    FROM unnest(p_item_ids) requested_id
  ), eligible AS MATERIALIZED (
    SELECT i.id AS item_id, i.lexeme_id, i.expression_id
    FROM requested r
    JOIN public.lexeme_processing_items i
      ON i.id=r.item_id AND i.job_id=p_job_id
    LEFT JOIN private.d10_job_enrichment_item_state_v1 state
      ON state.job_id=p_job_id AND state.chain=p_chain AND state.item_id=i.id
    WHERE state.item_id IS NULL
       OR (state.status='retry' AND coalesce(state.next_retry_at,'-infinity'::timestamptz)<=clock_timestamp())
       OR (state.status='processing' AND coalesce(state.started_at,'-infinity'::timestamptz)
             <= clock_timestamp()-make_interval(secs=>p_stale_seconds))
  ), claimed AS (
    INSERT INTO private.d10_job_enrichment_item_state_v1 AS state(
      job_id,chain,item_id,lexeme_id,expression_id,status,started_at,
      finished_at,next_retry_at,outcome_code,last_error,result_evidence,updated_at
    )
    SELECT p_job_id,p_chain,e.item_id,e.lexeme_id,e.expression_id,'processing',
      clock_timestamp(),NULL,NULL,NULL,NULL,'{}'::jsonb,clock_timestamp()
    FROM eligible e
    ON CONFLICT (job_id,chain,item_id) DO UPDATE SET
      status='processing',started_at=clock_timestamp(),finished_at=NULL,
      next_retry_at=NULL,outcome_code=NULL,last_error=NULL,
      lexeme_id=excluded.lexeme_id,expression_id=excluded.expression_id,
      updated_at=clock_timestamp()
    RETURNING state.item_id
  )
  SELECT claimed.item_id FROM claimed ORDER BY claimed.item_id;
END;
$function$
