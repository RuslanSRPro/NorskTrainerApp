-- C-1207-17 (09.12.2026): READ-ONLY diagnostic access to the inputs of the high reviews (timing study of the review
-- timeouts, queries 1082 / 1084). Returns the continuation rows of the last p_days days (at most 500): the stored
-- reviewed input (proposal, context, missing, both fingerprints) with the card lemma, the outcome fields and the review
-- time kept in the evidence, plus the high-review timeouts of the AI usage rows of those jobs (ms = the window). Nothing is written; service_role only (the continuation table stays private).
CREATE OR REPLACE FUNCTION public.d10_ai_review_diag_inputs_v1(p_days integer DEFAULT 7)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  WITH x AS (SELECT * FROM private.d10_ai_review_continuation_v1 c
        WHERE c.created_at > now() - make_interval(days => least(greatest(coalesce(p_days, 7), 1), 30))
        ORDER BY c.created_at DESC LIMIT 500)
  SELECT jsonb_build_object('rows', (SELECT coalesce(jsonb_agg(jsonb_build_object(
           'id', x.id, 'job_id', x.job_id, 'entity_id', x.entity_id, 'lemma', e.lemma, 'path', x.path, 'status', x.status,
           'timeout_count', x.timeout_count, 'refusal_code', x.refusal_code, 'close_note', left(x.close_note, 300),
           'created_at', x.created_at, 'proposal_sha', x.proposal_sha, 'context_sha', x.context_sha,
           'missing', to_jsonb(x.missing), 'proposal', x.proposal, 'context', x.context,
           'review_ms', x.review_evidence -> 'review_ms', 'review_status', x.review_evidence ->> 'status')
           ORDER BY x.created_at), '[]'::jsonb)
      FROM x LEFT JOIN public.expression_catalog e ON e.id = x.entity_id),
    'usage_timeouts', (SELECT coalesce(jsonb_agg(jsonb_build_object('job_id', a.job_id, 'risk_group', a.risk_group, 'ms', a.ms) ORDER BY a.id), '[]'::jsonb)
      FROM private.d10_ai_usage_v1 a
      WHERE a.job_id IN (SELECT job_id FROM x) AND a.stage = 'expression_review' AND a.effort = 'high' AND a.outcome = 'timeout'));
$fn$;
REVOKE ALL ON FUNCTION public.d10_ai_review_diag_inputs_v1(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_diag_inputs_v1(integer) TO service_role;
