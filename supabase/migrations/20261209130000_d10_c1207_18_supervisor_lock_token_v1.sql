-- C-1207-18 (decided 09.12.2026): the supervisor lock has an owner. Before: claim_pipeline_supervisor_job set locked_at
-- (stale after the caller's seconds, default 25), release_pipeline_supervisor_job cleared it for ANY caller, the in-tick
-- renewal and the state upsert (saveState) checked nobody - a late handler of an old tick could release or overwrite the
-- lock and the state of a newer run. Now every claim hands out a token; renewal, state save and release succeed only for
-- the CURRENT token (the claim of a stale lock replaces it, so a late handler's calls return false and change nothing).
-- One stale time for every way of claiming (cron, kick, manual, recovery): at least 120 s, longer than the longest step.
ALTER TABLE public.pipeline_supervisor_state ADD COLUMN IF NOT EXISTS lock_token uuid;

CREATE OR REPLACE FUNCTION public.d10_supervisor_claim_v2(p_job_id uuid, p_stale_seconds integer DEFAULT 120)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public' AS $fn$
DECLARE v_token uuid := gen_random_uuid(); v_rows integer;
BEGIN
  INSERT INTO public.pipeline_supervisor_state (job_id, stage) VALUES (p_job_id, 'orchestrator') ON CONFLICT (job_id) DO NOTHING;
  UPDATE public.pipeline_supervisor_state
     SET locked_at = now(), lock_token = v_token
   WHERE job_id = p_job_id
     AND (locked_at IS NULL OR locked_at < now() - make_interval(secs => greatest(coalesce(p_stale_seconds, 120), 120)))
     AND stage NOT IN ('done', 'needs_manual_review');
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN CASE WHEN v_rows > 0 THEN v_token END;
END $fn$;

CREATE OR REPLACE FUNCTION public.d10_supervisor_renew_v2(p_job_id uuid, p_token uuid)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $fn$
  WITH u AS (UPDATE public.pipeline_supervisor_state SET locked_at = now()
              WHERE job_id = p_job_id AND lock_token = p_token AND p_token IS NOT NULL RETURNING 1)
  SELECT EXISTS (SELECT 1 FROM u);
$fn$;

CREATE OR REPLACE FUNCTION public.d10_supervisor_release_v2(p_job_id uuid, p_token uuid)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $fn$
  WITH u AS (UPDATE public.pipeline_supervisor_state SET locked_at = NULL, lock_token = NULL
              WHERE job_id = p_job_id AND lock_token = p_token AND p_token IS NOT NULL RETURNING 1)
  SELECT EXISTS (SELECT 1 FROM u);
$fn$;

-- the state of the job, written only by the lock owner (p_row = the columns saveState writes)
CREATE OR REPLACE FUNCTION public.d10_supervisor_save_state_v2(p_job_id uuid, p_token uuid, p_row jsonb)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $fn$
  WITH u AS (
    UPDATE public.pipeline_supervisor_state s SET
      stage = coalesce(p_row ->> 'stage', s.stage),
      enrichment_chain_index = coalesce((p_row ->> 'enrichment_chain_index')::integer, s.enrichment_chain_index),
      enrichment_offsets = coalesce(p_row -> 'enrichment_offsets', s.enrichment_offsets),
      audit_offset = coalesce((p_row ->> 'audit_offset')::integer, s.audit_offset),
      last_error = p_row ->> 'last_error',
      last_error_kept = CASE WHEN p_row ? 'last_error_kept' THEN p_row ->> 'last_error_kept' ELSE s.last_error_kept END,
      last_error_kept_at = CASE WHEN p_row ? 'last_error_kept_at' THEN (p_row ->> 'last_error_kept_at')::timestamptz ELSE s.last_error_kept_at END,
      updated_at = now()
    WHERE s.job_id = p_job_id AND s.lock_token = p_token AND p_token IS NOT NULL RETURNING 1)
  SELECT EXISTS (SELECT 1 FROM u);
$fn$;

-- the old claim keeps its signature for manual use, but follows the same rules (>= 120 s, a token is set)
CREATE OR REPLACE FUNCTION public.claim_pipeline_supervisor_job(p_job_id uuid, p_stale_seconds integer DEFAULT 120)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $fn$
  SELECT public.d10_supervisor_claim_v2(p_job_id, p_stale_seconds) IS NOT NULL;
$fn$;

-- C-1207-18: the items of the job's AI chain that wait for a review continuation (an open, not currently claimed row
-- whose chain item is still not final): the supervisor runs the long continuation step only when there are some
CREATE OR REPLACE FUNCTION public.d10_job_open_review_continuations_v1(p_job_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT coalesce(jsonb_agg(DISTINCT c.entity_id), '[]'::jsonb)
  FROM private.d10_ai_review_continuation_v1 c
  JOIN private.d10_job_enrichment_item_state_v1 s
    ON s.job_id = c.job_id AND s.chain = 'expression_ai_fallback' AND s.expression_id = c.entity_id
  WHERE c.job_id = p_job_id AND c.entity_kind = 'expression' AND c.status = 'open'
    AND (c.claimed_until IS NULL OR c.claimed_until <= now())
    -- due now: a deferred item waits for its retry time (otherwise a long step would be started for an item that cannot
    -- be claimed yet); an item held by a running call ('processing') is not a candidate
    AND s.status = 'retry' AND (s.next_retry_at IS NULL OR s.next_retry_at <= now());
$fn$;

REVOKE ALL ON FUNCTION public.d10_supervisor_claim_v2(uuid, integer), public.d10_supervisor_renew_v2(uuid, uuid),
  public.d10_supervisor_release_v2(uuid, uuid), public.d10_supervisor_save_state_v2(uuid, uuid, jsonb),
  public.claim_pipeline_supervisor_job(uuid, integer), public.d10_job_open_review_continuations_v1(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_supervisor_claim_v2(uuid, integer), public.d10_supervisor_renew_v2(uuid, uuid),
  public.d10_supervisor_release_v2(uuid, uuid), public.d10_supervisor_save_state_v2(uuid, uuid, jsonb),
  public.claim_pipeline_supervisor_job(uuid, integer), public.d10_job_open_review_continuations_v1(uuid) TO service_role;
