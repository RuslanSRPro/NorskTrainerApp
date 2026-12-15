-- Rollback of C-1215-02 / M314 (supabase/migrations/20261215120000_d10_c1215_02_word_verdict_owner.sql).
-- FIRST deploy the earlier ai-enrichment-worker and job-enrichment-batch-worker (they call the function dropped here).
BEGIN;
SET LOCAL lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.d10_publish_word_owned_v1(uuid, jsonb, jsonb, jsonb);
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
-- the earlier workers never read word verdicts
UPDATE private.d10_ai_review_continuation_v1 SET status = 'superseded', close_note = 'C-1215-02 rolled back', claim_token = NULL,
       claimed_until = NULL, updated_at = now() WHERE entity_kind = 'lexeme' AND status IN ('open', 'reviewed');
COMMIT;
