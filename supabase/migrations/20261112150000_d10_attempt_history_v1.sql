-- D10_attempt_history_v1 (12.11.2026, finding 2): the cause of a repeated item attempt is no longer lost.
-- Found (488, job ceb88be2): 23 NAOB items needed 2-3 attempts, but the item journal kept no error text: every new
-- claim of the item clears last_error / outcome_code, and the final "done" overwrites them. Only the platform logs
-- showed the cause (rate limit on function -> function calls).
-- Now: every retry / failed outcome (and every recovered stale "processing") appends one entry
-- {at, status, code, error (first 300 chars)} to result_evidence.attempt_history of the item, last 5 kept; the entry
-- survives the next claim and the final outcome. Retry logic, statuses and counters are not changed.
-- Patched on the LIVE text (rule Q4, anchors compared without CR - rule Q4a); exactly one match or nothing changes;
-- a repeated run does nothing. Rollback: analysis-matrix/db-live/functions/public.d10_record_enrichment_outcome_v1.sql,
-- public.d10_claim_enrichment_residue_v1.sql.

CREATE OR REPLACE FUNCTION private.d10_attempt_history_push_v1(p_history jsonb, p_entry jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SET search_path TO 'pg_catalog'
AS $fn$
  SELECT coalesce(jsonb_agg(x.e ORDER BY x.ord), '[]'::jsonb)
  FROM (
    SELECT t.e, t.ord
    FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(p_history) = 'array' THEN p_history ELSE '[]'::jsonb END
           || jsonb_build_array(p_entry)) WITH ORDINALITY AS t(e, ord)
    ORDER BY t.ord DESC
    LIMIT 5
  ) x;
$fn$;

DO $mig$
DECLARE
  v_def text := replace(pg_get_functiondef(
    'public.d10_record_enrichment_outcome_v1(uuid,text,uuid,text,text,text,jsonb,integer)'::regprocedure), E'\r', '');
  v_a constant text := replace($a$      result_evidence=coalesce(p_evidence,'{}'::jsonb),$a$, E'\r', '');
  v_n constant text := replace($n$      -- D10_attempt_history_v1 (12.11.2026): a retry / failed outcome is appended to attempt_history (last 5);
      -- the history survives the next claim and the final outcome, so the cause of a repeat stays visible.
      result_evidence=coalesce(p_evidence,'{}'::jsonb) || CASE
        WHEN p_status IN ('retry','failed') THEN jsonb_build_object('attempt_history',
          private.d10_attempt_history_push_v1(state.result_evidence->'attempt_history',
            jsonb_build_object('at', clock_timestamp(), 'status', p_status,
              'code', nullif(btrim(p_outcome_code),''), 'error', left(p_error, 300))))
        WHEN state.result_evidence ? 'attempt_history' THEN
          jsonb_build_object('attempt_history', state.result_evidence->'attempt_history')
        ELSE '{}'::jsonb END,$n$, E'\r', '');
  v_count integer;
BEGIN
  IF position('D10_attempt_history_v1' IN v_def) > 0 THEN
    RAISE NOTICE 'd10_record_enrichment_outcome_v1: already patched';
    RETURN;
  END IF;
  v_count := (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a);
  IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: anchor found % times in d10_record_enrichment_outcome_v1, nothing changed', v_count; END IF;
  EXECUTE replace(v_def, v_a, v_n);
  RAISE NOTICE 'd10_record_enrichment_outcome_v1: patched';
END
$mig$;

DO $mig$
DECLARE
  v_def text := replace(pg_get_functiondef(
    'public.d10_claim_enrichment_residue_v1(uuid,text,uuid[],integer)'::regprocedure), E'\r', '');
  v_a constant text := replace($a$      last_error='worker ended before recording an enrichment outcome',
      updated_at=clock_timestamp()$a$, E'\r', '');
  v_n constant text := replace($n$      last_error='worker ended before recording an enrichment outcome',
      -- D10_attempt_history_v1 (12.11.2026): the recovered stale attempt is kept in attempt_history (last 5).
      result_evidence=state.result_evidence || jsonb_build_object('attempt_history',
        private.d10_attempt_history_push_v1(state.result_evidence->'attempt_history',
          jsonb_build_object('at', clock_timestamp(),
            'status', CASE WHEN state.attempt_count+1>=3 THEN 'failed' ELSE 'retry' END,
            'code', CASE WHEN state.attempt_count+1>=3 THEN 'stale_processing_exhausted' ELSE 'stale_processing_recovered' END,
            'error', 'worker ended before recording an enrichment outcome'))),
      updated_at=clock_timestamp()$n$, E'\r', '');
  v_count integer;
BEGIN
  IF position('D10_attempt_history_v1' IN v_def) > 0 THEN
    RAISE NOTICE 'd10_claim_enrichment_residue_v1: already patched';
    RETURN;
  END IF;
  v_count := (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a);
  IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: anchor found % times in d10_claim_enrichment_residue_v1, nothing changed', v_count; END IF;
  EXECUTE replace(v_def, v_a, v_n);
  RAISE NOTICE 'd10_claim_enrichment_residue_v1: patched';
END
$mig$;

SELECT 'd10_record_enrichment_outcome_v1 patched' AS check_name,
  (position('D10_attempt_history_v1' IN pg_get_functiondef(
    'public.d10_record_enrichment_outcome_v1(uuid,text,uuid,text,text,text,jsonb,integer)'::regprocedure)) > 0)::text AS result
UNION ALL
SELECT 'd10_claim_enrichment_residue_v1 patched',
  (position('D10_attempt_history_v1' IN pg_get_functiondef(
    'public.d10_claim_enrichment_residue_v1(uuid,text,uuid[],integer)'::regprocedure)) > 0)::text
UNION ALL
SELECT 'history keeps last 5 of 6 (expect 2..6)',
  (SELECT string_agg(e->>'n', ',' ORDER BY ord) FROM jsonb_array_elements(
     private.d10_attempt_history_push_v1(
       '[{"n":1},{"n":2},{"n":3},{"n":4},{"n":5}]'::jsonb, '{"n":6}'::jsonb)) WITH ORDINALITY AS t(e, ord));
