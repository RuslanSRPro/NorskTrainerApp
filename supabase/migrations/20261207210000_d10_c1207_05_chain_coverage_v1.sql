-- 20261207210000_d10_c1207_05_chain_coverage_v1.sql  (C-1207-05, decided 07.12.2026, groups 2-3)
-- A chain is complete only by the per-item journal. The set of a chain (the same rules as its page query in
-- job-enrichment-batch-worker; checked against the data by queries 1030 / 1031) and its items without a final outcome:
--   word chains (lexeme_translation, authoritative, authoritative_ai_fallback, lexin_example_translation,
--     translation_canonicalization, translation_reorder, forms): semantic_audit + token + lexeme_id
--     (forms records the parts of speech without forms as no_data forms_not_applicable_pos since C-1207-05);
--   expression chains (naob, naob_synonyms, expression_translation): expression item enrichable
--     (d10_expression_item_enrichable_v2); expression_ai_fallback: the same at semantic_audit / admission_gate;
--   ordbokene: a card with a lemma at semantic_audit, or at admission_gate as an injected family item of this job.
-- An item counts as covered by another item of the same card in the chain that has a final outcome (the chains send
-- one item per card). The supervisor asks at the end of a chain's pages (d10_chain_uncovered_items_v1): items left ->
-- one more pass, then each remaining item gets its own outcome failed / CHAIN_NOT_REACHED
-- (d10_close_uncovered_chain_items_v1) - listed by the problem list as an enrichment error with that code.
-- Adds only. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION private.d10_chain_items_v1(p_job_id uuid, p_chain text)
RETURNS TABLE(item_id uuid, card uuid, lexeme_id uuid, expression_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT i.id, coalesce(i.lexeme_id, i.expression_id), i.lexeme_id, i.expression_id
  FROM public.lexeme_processing_items i
  WHERE i.job_id = p_job_id AND CASE
    WHEN p_chain IN ('lexeme_translation', 'authoritative', 'authoritative_ai_fallback', 'lexin_example_translation',
                     'translation_canonicalization', 'translation_reorder', 'forms')
      THEN i.current_stage = 'semantic_audit' AND i.lexeme_id IS NOT NULL AND i.match_type = 'token'
    WHEN p_chain IN ('naob', 'naob_synonyms', 'expression_translation')
      THEN i.expression_id IS NOT NULL AND i.match_type = 'expression' AND private.d10_expression_item_enrichable_v2(i)
    WHEN p_chain = 'expression_ai_fallback'
      THEN i.expression_id IS NOT NULL AND i.match_type = 'expression' AND private.d10_expression_item_enrichable_v2(i)
        AND i.current_stage IN ('semantic_audit', 'admission_gate')
    WHEN p_chain = 'ordbokene'
      THEN (i.expression_id IS NOT NULL OR i.lexeme_id IS NOT NULL)
        AND nullif(coalesce(i.normalized_lemma, i.surface_form), '') IS NOT NULL
        AND (i.current_stage = 'semantic_audit' OR (i.current_stage = 'admission_gate' AND EXISTS (
          SELECT 1 FROM private.d10_job_family_injections_v1 f WHERE f.job_id = i.job_id AND f.item_id = i.id)))
    ELSE false END;
$fn$;
REVOKE ALL ON FUNCTION private.d10_chain_items_v1(uuid, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.d10_chain_uncovered_rows_v1(p_job_id uuid, p_chain text)
RETURNS TABLE(item_id uuid, lexeme_id uuid, expression_id uuid, journal_status text)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  WITH c AS (SELECT * FROM private.d10_chain_items_v1(p_job_id, p_chain)),
  st AS (SELECT s.item_id, s.status FROM private.d10_job_enrichment_item_state_v1 s
         WHERE s.job_id = p_job_id AND s.chain = p_chain),
  final_cards AS (SELECT DISTINCT c.card FROM c JOIN st ON st.item_id = c.item_id
                  WHERE st.status IN ('done', 'no_data', 'failed'))
  SELECT c.item_id, c.lexeme_id, c.expression_id, st.status
  FROM c LEFT JOIN st ON st.item_id = c.item_id
  WHERE coalesce(st.status, '') NOT IN ('done', 'no_data', 'failed')
    AND c.card NOT IN (SELECT card FROM final_cards);
$fn$;
REVOKE ALL ON FUNCTION private.d10_chain_uncovered_rows_v1(uuid, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.d10_chain_uncovered_items_v1(p_job_id uuid, p_chain text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT jsonb_build_object('chain', p_chain,
    'in_set', (SELECT count(*) FROM private.d10_chain_items_v1(p_job_id, p_chain)),
    'uncovered', (SELECT count(*) FROM private.d10_chain_uncovered_rows_v1(p_job_id, p_chain)),
    'sample', coalesce((SELECT jsonb_agg(u.item_id) FROM (SELECT item_id FROM private.d10_chain_uncovered_rows_v1(p_job_id, p_chain)
                                                       ORDER BY item_id LIMIT 20) u), '[]'::jsonb));
$fn$;
REVOKE ALL ON FUNCTION public.d10_chain_uncovered_items_v1(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_chain_uncovered_items_v1(uuid, text) TO service_role;

CREATE OR REPLACE FUNCTION public.d10_close_uncovered_chain_items_v1(p_job_id uuid, p_chain text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE n integer;
BEGIN
  INSERT INTO private.d10_job_enrichment_item_state_v1 AS s
    (job_id, chain, item_id, lexeme_id, expression_id, status, outcome_code, finished_at, last_error, result_evidence)
  SELECT p_job_id, p_chain, u.item_id, u.lexeme_id, u.expression_id, 'failed', 'chain_not_reached', clock_timestamp(),
    'CHAIN_NOT_REACHED: the chain ended its pages and one more pass without an outcome for this item (C-1207-05)',
    jsonb_build_object('coverage', 'chain_not_reached', 'journal_status_before', u.journal_status)
  FROM private.d10_chain_uncovered_rows_v1(p_job_id, p_chain) u
  ON CONFLICT (job_id, chain, item_id) DO UPDATE
    SET status = 'failed', outcome_code = 'chain_not_reached', finished_at = clock_timestamp(),
        next_retry_at = NULL, last_error = excluded.last_error, result_evidence = s.result_evidence || excluded.result_evidence,
        updated_at = clock_timestamp()
    WHERE s.status NOT IN ('done', 'no_data', 'failed');
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_close_uncovered_chain_items_v1(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_close_uncovered_chain_items_v1(uuid, text) TO service_role;

-- Check (read-only)
SELECT 'chain set + uncovered items' AS object,
  to_regprocedure('public.d10_chain_uncovered_items_v1(uuid,text)') IS NOT NULL AS ok
UNION ALL SELECT 'close uncovered items with CHAIN_NOT_REACHED',
  pg_get_functiondef('public.d10_close_uncovered_chain_items_v1(uuid,text)'::regprocedure) LIKE '%CHAIN_NOT_REACHED%'
UNION ALL SELECT 'latest finished job: no uncovered item in the chains (expected true; forms left out - before C-1207-05 the parts of speech without forms had no record)',
  coalesce((SELECT bool_and((public.d10_chain_uncovered_items_v1(j.id, c.chain)->>'uncovered')::int = 0)
            FROM (SELECT id FROM public.lexeme_processing_jobs WHERE status IN ('completed', 'needs_manual_review')
                  ORDER BY created_at DESC LIMIT 1) j
            CROSS JOIN (VALUES ('ordbokene'), ('naob'), ('naob_synonyms'), ('lexeme_translation'), ('expression_translation'),
                               ('authoritative'), ('expression_ai_fallback'), ('authoritative_ai_fallback'),
                               ('translation_reorder'), ('translation_canonicalization'),
                               ('lexin_example_translation')) c(chain)), true);
