-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.get_job_problem_items_v2(p_job_id uuid)
 RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid, is_final boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  WITH r AS MATERIALIZED (SELECT * FROM public.get_job_problem_items_v1(p_job_id)),
  parked AS MATERIALIZED (
    SELECT lower(btrim(c.target_text)) AS t, min(c.target_text) AS txt,
           CASE WHEN bool_or(c.target_kind = 'expression') THEN 'expression' ELSE 'word' END AS k,
           min(c.verification_evidence ->> 'stage2_unfinished_reason') AS why
    FROM public.synonym_candidate_queue c
    WHERE c.source_job_id = p_job_id AND c.dispatch_status = 'not_dispatchable'
      AND c.verification_evidence ? 'stage2_unfinished'
    GROUP BY 1),
  -- C-1201-12: items of a FINISHED job that never left source_checks (promotion did not run for them)
  stuck AS MATERIALIZED (
    SELECT i.normalized_lemma AS lem, CASE WHEN i.match_type = 'expression' THEN 'expression' ELSE 'word' END AS k
    FROM public.lexeme_processing_items i JOIN public.lexeme_processing_jobs jb ON jb.id = i.job_id
    WHERE i.job_id = p_job_id AND i.current_stage = 'source_checks'
      AND jb.status IN ('completed', 'needs_manual_review')),
  -- C-1201-12: a skipped orchestrator stage (or its light mode) of this job
  skipped AS MATERIALIZED (
    SELECT key AS k FROM public.pipeline_supervisor_state s, jsonb_object_keys(coalesce(s.enrichment_offsets, '{}'::jsonb)) key
    WHERE s.job_id = p_job_id AND key IN ('__d10_orchestrator_skipped_v2__', '__d10_orchestrator_light_v2__')
      AND s.enrichment_offsets ->> key = '1'),
  x AS (
    SELECT r.lemma, r.kind, r.reason, r.detail, r.lexeme_id FROM r
    WHERE NOT (r.reason IN ('synonym_not_found', 'synonym_unfinished')
               AND lower(btrim(r.lemma)) IN (SELECT parked.t FROM parked))
    UNION ALL
    SELECT parked.txt, parked.k, 'synonym_unfinished', parked.why, NULL::uuid FROM parked
    UNION ALL
    SELECT stuck.lem, stuck.k, 'not_processed', 'promotion_not_run', NULL::uuid FROM stuck
    UNION ALL
    SELECT '—', 'step', 'step_skipped', skipped.k, NULL::uuid FROM skipped),
  roots AS (
    SELECT DISTINCT x.lexeme_id AS card FROM x
    WHERE x.lexeme_id IS NOT NULL AND x.reason <> 'example_reserve' AND public.d10_problem_is_final_v1(x.reason, x.detail)
    UNION
    SELECT rr.lexeme_id FROM private.d10_ai_review_rejections_v1 rr
    WHERE rr.job_id = p_job_id AND public.d10_problem_is_final_v1(rr.reason, NULL))
  SELECT x.lemma, x.kind, x.reason, x.detail, x.lexeme_id,
         public.d10_problem_is_final_v1(x.reason, x.detail)
         OR (x.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
             AND coalesce(x.detail, '') NOT LIKE 'reference card:%'
             AND EXISTS (SELECT 1 FROM roots WHERE roots.card = x.lexeme_id))
  FROM x ORDER BY x.reason, x.lemma;
END $function$
