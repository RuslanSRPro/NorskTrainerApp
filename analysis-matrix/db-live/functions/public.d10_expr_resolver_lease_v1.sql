-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.d10_expr_resolver_lease_v1(p_limit integer DEFAULT 5)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_rows jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(20261029, 1);
  UPDATE public.synonym_expression_resolution_v1 r SET status = 'queued', updated_at = now()
  WHERE r.status = 'parent_waiting'
    AND (r.parent_job_id IS NULL OR EXISTS (
      SELECT 1 FROM public.lexeme_processing_jobs j
      WHERE j.id = r.parent_job_id AND j.status IN ('completed', 'needs_manual_review', 'failed', 'cancelled'))
      -- C-1114-07: the head word is an item of stage 2 of a running job: its Ordbøkene chain has run
      OR EXISTS (SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE r.evidence ? 'stage2_head_item' AND e.job_id = r.parent_job_id
          AND e.item_id::text = r.evidence->>'stage2_head_item' AND e.chain = 'ordbokene'
          AND e.status IN ('done', 'no_data')));

  WITH picked AS (
    SELECT r.norm_text FROM public.synonym_expression_resolution_v1 r
    WHERE (r.status = 'queued'
       OR (r.status = 'retry_wait' AND coalesce(r.next_attempt_at, now()) <= now())
       OR (r.status = 'processing' AND r.lease_until <= now()))
      AND NOT (
        EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.source_active AND c.origin_depth=0
          AND lower(btrim(c.target_text))=r.norm_text AND c.verification_evidence ? 'stage2_unfinished')
        AND NOT EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.source_active AND c.origin_depth=0
          AND lower(btrim(c.target_text))=r.norm_text AND c.dispatch_status IN ('pending','awaiting_parent')
          AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished'))
      )
    ORDER BY r.updated_at
    LIMIT least(greatest(coalesce(p_limit, 5), 1), 20)
    FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE public.synonym_expression_resolution_v1 r
    SET status = 'processing', lease_token = gen_random_uuid(), lease_until = now() + interval '5 minutes',
        attempts = r.attempts + 1, updated_at = now()
    FROM picked WHERE r.norm_text = picked.norm_text
    RETURNING r.norm_text, r.lease_token, r.rounds, r.attempts, r.kind
  )
  SELECT coalesce(jsonb_agg(to_jsonb(upd)), '[]'::jsonb) INTO v_rows FROM upd;
  RETURN jsonb_build_object('ok', true, 'rows', v_rows);
END
$function$
