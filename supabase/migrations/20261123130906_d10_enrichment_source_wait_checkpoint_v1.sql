-- Quota/time-budget waiting is not an enrichment failure attempt.
CREATE OR REPLACE FUNCTION public.d10_claim_enrichment_budget_v1(p_job_id uuid,p_chain text,p_item_ids uuid[],p_stale_seconds integer DEFAULT 180)
RETURNS SETOF jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public AS $fn$
DECLARE v_ids uuid[];
BEGIN
 SELECT array_agg(t.item_id) INTO v_ids FROM public.d10_claim_enrichment_residue_v1(p_job_id,p_chain,p_item_ids,p_stale_seconds) t;
 RETURN QUERY SELECT jsonb_build_object('item_id',s.item_id,'started_at',s.started_at)
 FROM private.d10_job_enrichment_item_state_v1 s
 WHERE s.job_id=p_job_id AND s.chain=p_chain AND s.item_id=ANY(v_ids);
END $fn$;
CREATE OR REPLACE FUNCTION public.d10_release_enrichment_budget_v1(p_job_id uuid,p_chain text,p_claims jsonb,p_retry_at timestamptz DEFAULT NULL,p_reason text DEFAULT 'time_budget')
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public AS $fn$
DECLARE v_count integer;
BEGIN
 IF jsonb_typeof(p_claims)<>'array' OR jsonb_array_length(p_claims)>30 OR p_reason NOT IN ('time_budget','source_quota') THEN RAISE EXCEPTION 'invalid budget claims'; END IF;
 UPDATE private.d10_job_enrichment_item_state_v1 s
 SET status='retry',next_retry_at=greatest(clock_timestamp(),coalesce(p_retry_at,clock_timestamp())),
     outcome_code=CASE WHEN p_reason='source_quota' THEN 'source_quota_wait' ELSE 'time_budget_yield' END,
     last_error=NULL,updated_at=clock_timestamp()
 FROM jsonb_to_recordset(p_claims) x(item_id uuid,started_at timestamptz)
 WHERE s.job_id=p_job_id AND s.chain=p_chain AND s.item_id=x.item_id
   AND s.status='processing' AND s.started_at=x.started_at;
 GET DIAGNOSTICS v_count=ROW_COUNT;RETURN v_count;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_claim_enrichment_budget_v1(uuid,text,uuid[],integer) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.d10_release_enrichment_budget_v1(uuid,text,jsonb,timestamptz,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.d10_claim_enrichment_budget_v1(uuid,text,uuid[],integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.d10_release_enrichment_budget_v1(uuid,text,jsonb,timestamptz,text) TO service_role;
