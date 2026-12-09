-- 20261209100000_d10_c1207_16_ai_chain_states_v1.sql  (C-1207-16, decided 09.12.2026)
-- Job 4bde3706 (queries 1076 / 1077): after every AI chain had closed, job-completion-auditor «healed» incomplete items by
-- calling ai-enrichment-worker outside the journal (8 generation and 4 review calls); «som et tent lys», refused in its
-- chain (no_data, AI_SENSE_REF_UNKNOWN), got a translation written that the journal never saw. Now the auditor reads the
-- journal of the AI chains for its page and never generates: a final outcome of the chain in this job is the decision
-- (shown in the report), an item without a final outcome is routed back to the chains (pipeline-supervisor), never healed
-- directly. Read only.
SET lock_timeout = '5s'; SET statement_timeout = '120s';

CREATE OR REPLACE FUNCTION public.d10_job_ai_chain_states_v1(p_job_id uuid, p_item_ids uuid[])
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('item_id', s.item_id, 'chain', s.chain, 'status', s.status,
           'outcome_code', s.outcome_code, 'error_code', substring(coalesce(s.last_error, '') FROM '([A-Z][A-Z0-9_]{5,})'),
           'finished_at', s.finished_at) ORDER BY s.item_id, s.chain), '[]'::jsonb)
  FROM private.d10_job_enrichment_item_state_v1 s
  WHERE s.job_id = p_job_id AND s.item_id = ANY (coalesce(p_item_ids, '{}'::uuid[]))
    AND s.chain IN ('expression_ai_fallback', 'authoritative_ai_fallback');
$fn$;
REVOKE ALL ON FUNCTION public.d10_job_ai_chain_states_v1(uuid, uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_job_ai_chain_states_v1(uuid, uuid[]) TO service_role;

SELECT 'C-1207-16 check' AS step, to_regprocedure('public.d10_job_ai_chain_states_v1(uuid,uuid[])') IS NOT NULL AS chain_states_fn;
