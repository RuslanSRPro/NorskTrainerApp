-- Rollback of C-1215-03 / M315 (supabase/migrations/20261215190000_d10_c1215_03_paid_verdict_reuse.sql).
-- FIRST deploy the earlier ai-enrichment-worker and job-enrichment-batch-worker (they call the function dropped here).
BEGIN;
SET LOCAL lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.d10_ai_review_continuation_reuse_v1(text, text, uuid, integer);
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
COMMIT;
