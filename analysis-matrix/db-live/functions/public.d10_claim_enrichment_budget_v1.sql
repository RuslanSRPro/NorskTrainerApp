-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_chain text, p_item_ids uuid[], p_stale_seconds integer
CREATE OR REPLACE FUNCTION public.d10_claim_enrichment_budget_v1(p_job_id uuid, p_chain text, p_item_ids uuid[], p_stale_seconds integer DEFAULT 180)
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE v_ids uuid[];
BEGIN
 SELECT array_agg(t.item_id) INTO v_ids FROM public.d10_claim_enrichment_residue_v1(p_job_id,p_chain,p_item_ids,p_stale_seconds) t;
 RETURN QUERY SELECT jsonb_build_object('item_id',s.item_id,'started_at',s.started_at)
 FROM private.d10_job_enrichment_item_state_v1 s
 WHERE s.job_id=p_job_id AND s.chain=p_chain AND s.item_id=ANY(v_ids);
END $function$
