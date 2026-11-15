-- 20261114210000_d10_family_gate_own_checks_v1  (C-1114-15, decided 14.11.2026)
-- Family 360 gate (FAMILY_EXPRESSION_NOT_VERIFIED): a family expression is confirmed by THIS job's own checks.
-- Was: only expression_catalog.expression_review_status (computed from ordbokene_status / naob_status, which the
-- enrichment chains write AFTER the promotion) -> on the first analysis an expression with a fresh Ordbøkene article
-- (5 stars) was cut and passed only on a later analysis (query 547, 7 days: ~218 items cut, 73 of them with an
-- Ordbøkene article, 129 with a NAOB record). Now an expression is NOT "unverified" when one of these holds:
--   * the catalog already says verified (as before);
--   * this job's Ordbøkene or NAOB check found it as a registered entry or as the whole unit;
--   * it has exactly one Ordbøkene (BM) sub-article (the same rule that raises the rank of an expression in
--     promote_verification_results_for_job).
-- Still cut: family expressions with only a mention / only Lexin / Wiktionary (they get the grey enrichment as before).
-- promote_verification_results_for_job is not changed.
CREATE OR REPLACE FUNCTION public.d10_family_unverified_expression_items_v1(p_job_id uuid)
 RETURNS TABLE(item_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT f.item_id
  FROM private.d10_job_family_injections_v1 f
  JOIN public.lexeme_processing_items i
    ON i.id = f.item_id AND i.job_id = f.job_id AND i.expression_id = f.expression_id
  JOIN public.expression_catalog e ON e.id = f.expression_id
  WHERE f.job_id = p_job_id
    AND f.item_id IS NOT NULL
    AND coalesce(e.expression_review_status, '') <> 'verified'
    -- C-1114-15: confirmed by this job's own Ordbøkene / NAOB check (replaces the narrow NAOB exception
    -- D10_family_gate_naob_v1, which also needed catalog flags and a root binding)
    AND NOT EXISTS (SELECT 1 FROM public.lexeme_source_checks sc
                    WHERE sc.item_id = f.item_id AND sc.job_id = p_job_id
                      AND sc.source IN ('Ordbokene', 'NAOB')
                      AND sc.status IN ('done', 'partial') AND sc.found IS TRUE
                      AND (sc.registered_entry IS TRUE OR sc.whole_unit_match IS TRUE))
    -- C-1114-15: exactly one Ordbøkene (BM) sub-article of this expression
    AND (SELECT count(DISTINCT c.candidate_article_id::text)
         FROM public.ordbokene_expression_candidates c
         WHERE c.promoted_expression_id = e.id
           AND lower(btrim(c.normalized_key)) = lower(btrim(e.normalized_key))
           AND upper(c.candidate_dictionary_code) = 'BM'
           AND c.status IN ('promoted', 'duplicate')
           AND c.candidate_article_id IS NOT NULL
           AND c.parent_article_id IS NOT NULL) <> 1;
$function$;
