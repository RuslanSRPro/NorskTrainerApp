-- C-1215-03 / M315: a paid verdict is never lost to a closed row of its own proposal.
-- 1. d10_ai_review_continuation_reuse_v1 (new): the accepted verdict of exactly this proposal, basis and rules of the same
--    job is taken again although its row is closed (published, replaced, item ended) - no second review is paid for.
-- 2. d10_ai_review_continuation_open_v1: a row that ended without a refusal is opened again for a new verdict. Before, the
--    caller got claimed=false («another call holds it»), although nobody did, and paid for the review again each time.
-- A refused row stays refused. Apply BEFORE ai-enrichment-worker and job-enrichment-batch-worker.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '15s';

DO $check$
DECLARE v_open text;
BEGIN
  SELECT md5(replace(prosrc, E'\r', '')) INTO v_open FROM pg_proc WHERE oid = 'public.d10_ai_review_continuation_open_v1(jsonb,uuid,integer)'::regprocedure;
  IF v_open IS DISTINCT FROM '465fc48c720c29f9c661e0697b9f069e' THEN RAISE EXCEPTION 'C1215_03_BASELINE_DIFFERS: d10_ai_review_continuation_open_v1 %', v_open; END IF;
END $check$;

CREATE FUNCTION public.d10_ai_review_continuation_reuse_v1(p_prefix_key text, p_proposal_sha text, p_token uuid, p_ttl_s integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE c private.d10_ai_review_continuation_v1%ROWTYPE;
BEGIN
  IF p_token IS NULL OR p_ttl_s IS NULL OR p_ttl_s < 1 OR p_ttl_s > 600 THEN RAISE EXCEPTION 'CONTINUATION_CLAIM_INVALID'; END IF;
  -- the key holds the job, the card, the path, the basis, the fields, the rules, the reviewer and the proposal
  UPDATE private.d10_ai_review_continuation_v1
     SET status = 'reviewed', close_note = left('reused; was: ' || coalesce(close_note, status), 500),
         claim_token = p_token, claimed_until = now() + make_interval(secs => p_ttl_s), updated_at = now()
   WHERE continuation_key = p_prefix_key || ':' || p_proposal_sha AND status IN ('closed', 'superseded', 'failed')
     AND refusal_code IS NULL AND review_evidence IS NOT NULL AND review_evidence <> '{}'::jsonb
   RETURNING * INTO c;
  IF c.id IS NULL THEN RETURN NULL; END IF;
  RETURN jsonb_build_object('id', c.id, 'status', c.status, 'proposal', c.proposal, 'proposal_sha', c.proposal_sha,
    'context', c.context, 'generation_requests', c.generation_requests, 'timeout_count', c.timeout_count,
    'review_decision', NULL, 'review_evidence', c.review_evidence, 'claimed', true, 'claimed_until', c.claimed_until);
END $function$;
REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_reuse_v1(text, text, uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_reuse_v1(text, text, uuid, integer) TO service_role;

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
  -- C-1215-03: the row of this proposal ended without a refusal (published, replaced, failed): a new verdict needs it again
  UPDATE private.d10_ai_review_continuation_v1
     SET status = 'open', review_evidence = NULL, claim_token = NULL, claimed_until = NULL, updated_at = now(),
         close_note = left('opened again; was: ' || coalesce(close_note, status), 500)
   WHERE id = v_id AND status IN ('closed', 'superseded', 'failed') AND refusal_code IS NULL;
  v_claimed := public.d10_ai_review_continuation_claim_v1(v_id, p_token, p_ttl_s);
  RETURN (SELECT jsonb_build_object('id', c.id, 'status', c.status, 'proposal', c.proposal, 'proposal_sha', c.proposal_sha,
      'context', c.context, 'generation_requests', c.generation_requests, 'timeout_count', c.timeout_count,
      'review_decision', NULL, 'review_evidence', c.review_evidence, 'claimed', v_claimed, 'claimed_until', c.claimed_until)
    FROM private.d10_ai_review_continuation_v1 c WHERE c.id = v_id);
END $fn$;
COMMIT;
