-- C-1215-02 / M314: the kept verdict of a WORD (accepted, its write failed) is published only by the call that holds it,
-- and its row is closed in the same transaction - what d10_publish_expression_guarded_v1 already does for expressions.
-- The body of d10_publish_word_guarded_v1 is not changed. Apply BEFORE ai-enrichment-worker and job-enrichment-batch-worker.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '15s';

DO $check$
DECLARE v_word text; v_rec text;
BEGIN
  -- the stored bodies may have CRLF line ends: compared without them
  SELECT md5(replace(prosrc, E'\r', '')) INTO v_word FROM pg_proc WHERE oid = 'public.d10_publish_word_guarded_v1(uuid,jsonb,jsonb)'::regprocedure;
  SELECT md5(replace(prosrc, E'\r', '')) INTO v_rec FROM pg_proc WHERE oid = 'public.d10_ai_review_continuation_reconcile_v1(uuid)'::regprocedure;
  IF v_word IS DISTINCT FROM 'ddbff9b996e24106fc48d8212e220f88' THEN RAISE EXCEPTION 'C1215_02_BASELINE_DIFFERS: d10_publish_word_guarded_v1 %', v_word; END IF;
  IF v_rec IS DISTINCT FROM '950128989dac51571316120803ee4465' THEN RAISE EXCEPTION 'C1215_02_BASELINE_DIFFERS: d10_ai_review_continuation_reconcile_v1 %', v_rec; END IF;
END $check$;

CREATE FUNCTION public.d10_publish_word_owned_v1(p_lexeme_id uuid, p_actions jsonb, p_manifest jsonb, p_continuation jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE c private.d10_ai_review_continuation_v1%ROWTYPE; v_old_timeout text; v_res jsonb;
BEGIN
  IF jsonb_typeof(p_continuation) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'AI_CONTINUATION_NOT_OWNER: no continuation'; END IF;
  v_old_timeout := current_setting('lock_timeout');
  PERFORM set_config('lock_timeout', '200ms', true);
  BEGIN
    SELECT * INTO c FROM private.d10_ai_review_continuation_v1 WHERE id = (p_continuation ->> 'id')::uuid FOR UPDATE;
  EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
    RAISE EXCEPTION 'AI_BASIS_BUSY: the continuation is being written - the publication gives way';
  END;
  PERFORM set_config('lock_timeout', v_old_timeout, true);
  IF c.id IS NULL OR c.status IS DISTINCT FROM 'reviewed' OR c.claim_token IS NULL
     OR c.claim_token IS DISTINCT FROM (p_continuation ->> 'token')::uuid
     OR c.claimed_until IS NULL OR c.claimed_until <= now() OR c.context_sha IS DISTINCT FROM p_continuation ->> 'context_sha' THEN
    RAISE EXCEPTION 'AI_CONTINUATION_NOT_OWNER: the continuation is not held by this call (or its basis differs)';
  END IF;
  -- never another card's verdict
  IF c.entity_kind IS DISTINCT FROM 'lexeme' OR c.entity_id IS DISTINCT FROM p_lexeme_id THEN
    RAISE EXCEPTION 'AI_CONTINUATION_NOT_OWNER: the continuation belongs to another card (mismatch) - nothing written';
  END IF;
  -- the basis, the rows and the write itself: the same function as every word publication
  v_res := public.d10_publish_word_guarded_v1(p_lexeme_id, p_actions, p_manifest);
  UPDATE private.d10_ai_review_continuation_v1
     SET status = 'closed', close_note = left(coalesce(p_continuation ->> 'note', 'written'), 500),
         claim_token = NULL, claimed_until = NULL, updated_at = now()
   WHERE id = c.id;
  RETURN v_res || jsonb_build_object('continuation_closed', true);
END $function$;
REVOKE ALL ON FUNCTION public.d10_publish_word_owned_v1(uuid, jsonb, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_publish_word_owned_v1(uuid, jsonb, jsonb, jsonb) TO service_role;

-- the verdicts of items with a final outcome are closed: words (authoritative_ai_fallback) as well as expressions
CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_reconcile_v1(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_n integer;
BEGIN
  UPDATE private.d10_ai_review_continuation_v1 c
     SET status = CASE WHEN st.status = 'failed' THEN 'failed' ELSE 'closed' END,
         close_note = 'item final: ' || st.status || coalesce(' / ' || st.outcome_code, ''),
         claim_token = NULL, claimed_until = NULL, updated_at = now()
    FROM (SELECT CASE s.chain WHEN 'expression_ai_fallback' THEN 'expression' ELSE 'lexeme' END AS entity_kind,
                 CASE s.chain WHEN 'expression_ai_fallback' THEN coalesce(s.expression_id, s.lexeme_id) ELSE s.lexeme_id END AS entity_id,
                 (array_agg(s.status ORDER BY s.updated_at DESC))[1] AS status,
                 (array_agg(s.outcome_code ORDER BY s.updated_at DESC))[1] AS outcome_code
          FROM private.d10_job_enrichment_item_state_v1 s
          WHERE s.job_id = p_job_id AND s.chain IN ('expression_ai_fallback', 'authoritative_ai_fallback')
          GROUP BY 1, 2
          HAVING bool_and(s.status IN ('done', 'no_data', 'failed'))) st
   WHERE c.job_id = p_job_id AND c.entity_kind = st.entity_kind AND c.entity_id = st.entity_id AND c.status IN ('open', 'reviewed')
     AND (c.claimed_until IS NULL OR c.claimed_until <= now());
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $function$;
COMMIT;
