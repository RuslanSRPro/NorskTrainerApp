-- C-1207-08 (decided 08.12.2026): the continuation of a risky expression review (effort high) across calls of
-- ai-enrichment-worker. A deferred high review keeps the reviewed proposal (the next call reviews the same proposal,
-- no new generation); an accepted verdict is kept before the publish (a failed publish does not repeat the review);
-- a claim for a limited time keeps two calls from reviewing the same proposal; only real review timeouts count
-- (timeout_count). Written only through the functions below (service_role); nothing else reads or writes it.
CREATE TABLE IF NOT EXISTS private.d10_ai_review_continuation_v1 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  job_id uuid NOT NULL,
  entity_kind text NOT NULL CHECK (entity_kind IN ('expression', 'lexeme')),
  entity_id uuid NOT NULL,
  path text NOT NULL CHECK (path IN ('generation', 'g7')),
  prefix_key text NOT NULL,            -- job, card, path, basis, missing, policy, reviewer
  continuation_key text NOT NULL UNIQUE, -- prefix_key + the proposal fingerprint
  context_sha text NOT NULL,
  missing text[] NOT NULL,
  policy_version text NOT NULL,
  reviewer jsonb NOT NULL,
  sense_refs text[] NOT NULL DEFAULT '{}',
  proposal_sha text NOT NULL,
  proposal jsonb NOT NULL,
  context jsonb NOT NULL,
  generation_requests jsonb NOT NULL DEFAULT '[]'::jsonb,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'reviewed', 'closed', 'failed', 'superseded')),
  claim_token uuid,
  claimed_until timestamptz,
  timeout_count integer NOT NULL DEFAULT 0,
  review_evidence jsonb,
  close_note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS d10_ai_review_continuation_v1_live
  ON private.d10_ai_review_continuation_v1 (prefix_key, created_at DESC) WHERE status IN ('open', 'reviewed');
CREATE INDEX IF NOT EXISTS d10_ai_review_continuation_v1_job ON private.d10_ai_review_continuation_v1 (job_id);
REVOKE ALL ON TABLE private.d10_ai_review_continuation_v1 FROM PUBLIC, anon, authenticated;

-- the live row of an identity (open or reviewed, the latest), with whether it is claimed now
CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_find_v1(p_prefix_key text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT jsonb_build_object('id', c.id, 'status', c.status, 'proposal', c.proposal, 'proposal_sha', c.proposal_sha,
    'context', c.context, 'generation_requests', c.generation_requests, 'timeout_count', c.timeout_count,
    'review_decision', NULL, 'review_evidence', c.review_evidence,
    'claimed', c.claimed_until IS NOT NULL AND c.claimed_until > now())
  FROM private.d10_ai_review_continuation_v1 c
  WHERE c.prefix_key = p_prefix_key AND c.status IN ('open', 'reviewed')
  ORDER BY c.created_at DESC LIMIT 1;
$fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_find_v1(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_find_v1(text) TO service_role;

-- takes the row for p_token when it is free (no claim, an expired claim or already ours)
CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_claim_v1(p_id uuid, p_token uuid, p_ttl_s integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF p_token IS NULL OR p_ttl_s IS NULL OR p_ttl_s < 1 OR p_ttl_s > 600 THEN RAISE EXCEPTION 'CONTINUATION_CLAIM_INVALID'; END IF;
  UPDATE private.d10_ai_review_continuation_v1
     SET claim_token = p_token, claimed_until = now() + make_interval(secs => p_ttl_s), updated_at = now()
   WHERE id = p_id AND status IN ('open', 'reviewed')
     AND (claimed_until IS NULL OR claimed_until <= now() OR claim_token = p_token);
  RETURN FOUND;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_claim_v1(uuid, uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_claim_v1(uuid, uuid, integer) TO service_role;

-- stores the proposal once per key (an existing key keeps its row) and claims it; 'claimed' false = held by another call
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
  -- a closed / failed row of the same key is opened again only for a new proposal key: here it stays as it is
  v_claimed := public.d10_ai_review_continuation_claim_v1(v_id, p_token, p_ttl_s);
  RETURN (SELECT jsonb_build_object('id', c.id, 'status', c.status, 'proposal', c.proposal, 'proposal_sha', c.proposal_sha,
      'context', c.context, 'generation_requests', c.generation_requests, 'timeout_count', c.timeout_count,
      'review_decision', NULL, 'review_evidence', c.review_evidence, 'claimed', v_claimed)
    FROM private.d10_ai_review_continuation_v1 c WHERE c.id = v_id);
END $fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_open_v1(jsonb, uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_open_v1(jsonb, uuid, integer) TO service_role;

-- the accepted verdict, kept before the publish; only the holder of the claim
CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_reviewed_v1(p_id uuid, p_token uuid, p_evidence jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  UPDATE private.d10_ai_review_continuation_v1
     SET status = 'reviewed', review_evidence = p_evidence, updated_at = now()
   WHERE id = p_id AND status IN ('open', 'reviewed') AND claim_token = p_token AND claimed_until > now();
  RETURN FOUND;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_reviewed_v1(uuid, uuid, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_reviewed_v1(uuid, uuid, jsonb) TO service_role;

-- gives the row back (a real review timeout counts); returns the timeout count (-1: not the holder)
CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_release_v1(p_id uuid, p_token uuid, p_timed_out boolean)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_count integer;
BEGIN
  UPDATE private.d10_ai_review_continuation_v1
     SET claim_token = NULL, claimed_until = NULL, updated_at = now(),
         timeout_count = timeout_count + CASE WHEN p_timed_out THEN 1 ELSE 0 END
   WHERE id = p_id AND status IN ('open', 'reviewed') AND claim_token = p_token
  RETURNING timeout_count INTO v_count;
  RETURN coalesce(v_count, -1);
END $fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_release_v1(uuid, uuid, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_release_v1(uuid, uuid, boolean) TO service_role;

-- closes the row after a confirmed write (closed), at the timeout limit (failed) or for a changed proposal (superseded);
-- by its holder, or when nobody holds it
CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_close_v1(p_id uuid, p_token uuid, p_status text, p_note text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF p_status NOT IN ('closed', 'failed', 'superseded') THEN RAISE EXCEPTION 'CONTINUATION_STATUS_INVALID'; END IF;
  UPDATE private.d10_ai_review_continuation_v1
     SET status = p_status, close_note = left(p_note, 500), claim_token = NULL, claimed_until = NULL, updated_at = now()
   WHERE id = p_id AND status IN ('open', 'reviewed')
     AND (claim_token IS NULL OR claim_token = p_token OR claimed_until IS NULL OR claimed_until <= now());
  RETURN FOUND;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_close_v1(uuid, uuid, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_close_v1(uuid, uuid, text, text) TO service_role;
