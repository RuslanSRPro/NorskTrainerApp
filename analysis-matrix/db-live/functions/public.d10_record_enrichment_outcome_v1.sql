-- live definition (pg_get_functiondef), overloads: 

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
      result_evidence=coalesce(p_evidence,'{}'::jsonb),
      updated_at=clock_timestamp()
  WHERE state.job_id=p_job_id AND state.chain=p_chain AND state.item_id=p_item_id;

  IF NOT FOUND THEN RAISE EXCEPTION 'ENRICHMENT_OUTCOME_WITHOUT_CLAIM'; END IF;
END;
$function$
