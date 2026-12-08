-- C-1207-10 (decided 08.12.2026, job eb103e84: 5 review continuations left open while their items ended failed after
-- 3 attempts spent on waiting). Waiting for a continuation is not a failed attempt:
--  * d10_record_enrichment_wait_v1: retry WITHOUT attempt_count; wait_count grows only for real deferred runs (budget,
--    AI_RETRY_NEXT_CALL); a claim of another call or a review timeout (counted by the continuation: 2) do not count;
--    at the limit the item fails (continuation_wait_exhausted) and its live continuations are closed in the same step.
--  * a semantic G7 refusal of exactly one proposal and basis is kept (refusal_code) - the next call does not review the
--    old translation again; d10_ai_review_continuation_refused_v1 / _refusal_v1.
--  * opening a continuation supersedes the live rows of the same job, card and path with another basis / identity;
--    d10_ai_review_continuation_reconcile_v1 closes the live rows of items that already have a final outcome.
--  * find_v1 also returns claimed_until (the retry of a claimed item waits for the claim).
ALTER TABLE private.d10_job_enrichment_item_state_v1 ADD COLUMN IF NOT EXISTS wait_count integer NOT NULL DEFAULT 0;
ALTER TABLE private.d10_ai_review_continuation_v1 ADD COLUMN IF NOT EXISTS refusal_code text;

CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_find_v1(p_prefix_key text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT jsonb_build_object('id', c.id, 'status', c.status, 'proposal', c.proposal, 'proposal_sha', c.proposal_sha,
    'context', c.context, 'generation_requests', c.generation_requests, 'timeout_count', c.timeout_count,
    'review_decision', NULL, 'review_evidence', c.review_evidence,
    'claimed', c.claimed_until IS NOT NULL AND c.claimed_until > now(), 'claimed_until', c.claimed_until)
  FROM private.d10_ai_review_continuation_v1 c
  WHERE c.prefix_key = p_prefix_key AND c.status IN ('open', 'reviewed')
  ORDER BY c.created_at DESC LIMIT 1;
$fn$;

CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_open_v1(p_row jsonb, p_token uuid, p_ttl_s integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_id uuid; v_claimed boolean;
BEGIN
  IF jsonb_typeof(p_row) IS DISTINCT FROM 'object' OR coalesce(p_row->>'continuation_key', '') = ''
     OR coalesce(p_row->>'prefix_key', '') = '' OR p_row->'proposal' IS NULL OR coalesce(p_row->>'proposal_sha', '') = ''
     OR position(p_row->>'proposal_sha' IN p_row->>'continuation_key') = 0 THEN
    RAISE EXCEPTION 'CONTINUATION_ROW_INVALID';
  END IF;
  -- C-1207-10: a live row of the same job, card and path with another identity (another basis / missing / reviewer) is
  -- replaced explicitly; it never holds the job
  UPDATE private.d10_ai_review_continuation_v1
     SET status = 'superseded', close_note = 'replaced by another basis / identity', claim_token = NULL, claimed_until = NULL,
         updated_at = now()
   WHERE job_id = (p_row->>'job_id')::uuid AND entity_id = (p_row->>'entity_id')::uuid AND path = p_row->>'path'
     AND prefix_key <> p_row->>'prefix_key' AND status IN ('open', 'reviewed')
     AND (claimed_until IS NULL OR claimed_until <= now() OR claim_token = p_token);
  INSERT INTO private.d10_ai_review_continuation_v1 (job_id, entity_kind, entity_id, path, prefix_key, continuation_key,
    context_sha, missing, policy_version, reviewer, sense_refs, proposal_sha, proposal, context, generation_requests)
  VALUES ((p_row->>'job_id')::uuid, p_row->>'entity_kind', (p_row->>'entity_id')::uuid, p_row->>'path', p_row->>'prefix_key',
    p_row->>'continuation_key', p_row->>'context_sha',
    ARRAY(SELECT jsonb_array_elements_text(coalesce(p_row->'missing', '[]'::jsonb))), p_row->>'policy_version',
    coalesce(p_row->'reviewer', '{}'::jsonb), ARRAY(SELECT jsonb_array_elements_text(coalesce(p_row->'sense_refs', '[]'::jsonb))),
    p_row->>'proposal_sha', p_row->'proposal', coalesce(p_row->'context', 'null'::jsonb),
    coalesce(p_row->'generation_requests', '[]'::jsonb))
  ON CONFLICT (continuation_key) DO NOTHING;
  SELECT id INTO v_id FROM private.d10_ai_review_continuation_v1 WHERE continuation_key = p_row->>'continuation_key';
  v_claimed := public.d10_ai_review_continuation_claim_v1(v_id, p_token, p_ttl_s);
  RETURN (SELECT jsonb_build_object('id', c.id, 'status', c.status, 'proposal', c.proposal, 'proposal_sha', c.proposal_sha,
      'context', c.context, 'generation_requests', c.generation_requests, 'timeout_count', c.timeout_count,
      'review_decision', NULL, 'review_evidence', c.review_evidence, 'claimed', v_claimed, 'claimed_until', c.claimed_until)
    FROM private.d10_ai_review_continuation_v1 c WHERE c.id = v_id);
END $fn$;

-- a semantic G7 refusal kept for exactly this proposal and basis (by the holder of the claim)
CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_refused_v1(p_id uuid, p_token uuid, p_code text, p_evidence jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF coalesce(btrim(p_code), '') = '' THEN RAISE EXCEPTION 'CONTINUATION_REFUSAL_CODE_REQUIRED'; END IF;
  UPDATE private.d10_ai_review_continuation_v1
     SET status = 'closed', refusal_code = left(p_code, 300), review_evidence = p_evidence,
         close_note = left('refused: ' || p_code, 500), claim_token = NULL, claimed_until = NULL, updated_at = now()
   WHERE id = p_id AND status IN ('open', 'reviewed') AND claim_token = p_token AND claimed_until > now();
  RETURN FOUND;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_refused_v1(uuid, uuid, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_refused_v1(uuid, uuid, text, jsonb) TO service_role;

-- the kept semantic refusal of an identity and proposal (latest), or null
CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_refusal_v1(p_prefix_key text, p_proposal_sha text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT jsonb_build_object('id', c.id, 'status', c.status, 'proposal_sha', c.proposal_sha, 'refusal_code', c.refusal_code,
    'review_evidence', c.review_evidence)
  FROM private.d10_ai_review_continuation_v1 c
  WHERE c.prefix_key = p_prefix_key AND c.proposal_sha = p_proposal_sha AND c.refusal_code IS NOT NULL
  ORDER BY c.updated_at DESC LIMIT 1;
$fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_refusal_v1(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_refusal_v1(text, text) TO service_role;

-- a continuation wait of one claimed item: retry without attempt_count; wait_count only for a counting wait
CREATE OR REPLACE FUNCTION public.d10_record_enrichment_wait_v1(p_job_id uuid, p_chain text, p_item_id uuid, p_kind text,
  p_counts boolean, p_limit integer, p_retry_after_seconds integer, p_error text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_count integer; v_entity uuid; v_status text;
BEGIN
  IF p_job_id IS NULL OR p_item_id IS NULL OR p_kind NOT IN ('budget', 'next_call', 'claimed', 'timeout')
     OR p_limit IS NULL OR p_limit < 1 OR p_limit > 50
     OR p_retry_after_seconds IS NULL OR p_retry_after_seconds NOT BETWEEN 1 AND 3600 THEN
    RAISE EXCEPTION 'INVALID_ENRICHMENT_WAIT';
  END IF;
  SELECT s.wait_count + CASE WHEN p_counts THEN 1 ELSE 0 END, coalesce(s.expression_id, s.lexeme_id)
    INTO v_count, v_entity
  FROM private.d10_job_enrichment_item_state_v1 s
  WHERE s.job_id = p_job_id AND s.chain = p_chain AND s.item_id = p_item_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ENRICHMENT_WAIT_WITHOUT_CLAIM'; END IF;
  v_status := CASE WHEN v_count > p_limit THEN 'failed' ELSE 'retry' END;
  UPDATE private.d10_job_enrichment_item_state_v1 s
     SET status = v_status, wait_count = v_count,
         finished_at = CASE WHEN v_status = 'failed' THEN clock_timestamp() ELSE NULL END,
         next_retry_at = CASE WHEN v_status = 'retry' THEN clock_timestamp() + make_interval(secs => p_retry_after_seconds) ELSE NULL END,
         outcome_code = CASE WHEN v_status = 'failed' THEN 'continuation_wait_exhausted' ELSE 'continuation_pending' END,
         last_error = nullif(left(coalesce(p_error, ''), 2000), ''),
         result_evidence = coalesce(s.result_evidence, '{}'::jsonb) || jsonb_build_object('continuation_wait',
           jsonb_build_object('kind', p_kind, 'counted', p_counts, 'wait_count', v_count, 'limit', p_limit, 'at', clock_timestamp())),
         updated_at = clock_timestamp()
   WHERE s.job_id = p_job_id AND s.chain = p_chain AND s.item_id = p_item_id;
  IF v_status = 'failed' THEN
    UPDATE private.d10_ai_review_continuation_v1
       SET status = 'failed', close_note = 'continuation_wait_exhausted', claim_token = NULL, claimed_until = NULL, updated_at = now()
     WHERE job_id = p_job_id AND entity_id = v_entity AND status IN ('open', 'reviewed');
  END IF;
  RETURN jsonb_build_object('status', v_status, 'wait_count', v_count);
END $fn$;
REVOKE ALL ON FUNCTION public.d10_record_enrichment_wait_v1(uuid, text, uuid, text, boolean, integer, integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_record_enrichment_wait_v1(uuid, text, uuid, text, boolean, integer, integer, text) TO service_role;

-- live continuations of items that already have a final outcome in the job are closed (they never hold a job)
CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_reconcile_v1(p_job_id uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_n integer;
BEGIN
  UPDATE private.d10_ai_review_continuation_v1 c
     SET status = CASE WHEN st.status = 'failed' THEN 'failed' ELSE 'closed' END,
         close_note = 'item final: ' || st.status || coalesce(' / ' || st.outcome_code, ''),
         claim_token = NULL, claimed_until = NULL, updated_at = now()
    FROM (SELECT coalesce(s.expression_id, s.lexeme_id) AS entity_id,
                 (array_agg(s.status ORDER BY s.updated_at DESC))[1] AS status,
                 (array_agg(s.outcome_code ORDER BY s.updated_at DESC))[1] AS outcome_code
          FROM private.d10_job_enrichment_item_state_v1 s
          WHERE s.job_id = p_job_id AND s.chain = 'expression_ai_fallback'
          GROUP BY 1
          HAVING bool_and(s.status IN ('done', 'no_data', 'failed'))) st
   WHERE c.job_id = p_job_id AND c.entity_id = st.entity_id AND c.status IN ('open', 'reviewed')
     AND (c.claimed_until IS NULL OR c.claimed_until <= now());
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_reconcile_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_reconcile_v1(uuid) TO service_role;
