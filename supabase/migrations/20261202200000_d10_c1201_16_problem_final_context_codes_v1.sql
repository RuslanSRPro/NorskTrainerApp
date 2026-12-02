-- 20261202200000_d10_c1201_16_problem_final_context_codes_v1.sql  (C-1201-16, 02.12.2026)
-- d10_problem_is_final_v1 (C-1201-08) already said: the context codes SELECTED_BM_ARTICLE_REQUIRED and
-- SELECTED_ARTICLE_DEFINITION_MISSING are data gaps (fixable), never final. But a job problem "ai_rejected" was final
-- by its reason alone, and the job report packs these codes into it ("authoritative_ai_fallback:
-- SELECTED_BM_ARTICLE_REQUIRED", job a6938b72, "inn" preposition) -> hidden behind "show final" by mistake.
-- Now an ai_rejected whose detail carries only a context code (no AI / reviewer decision code) is not final.
-- Only this function changes; its callers (get_job_problem_items_v2, problem cards v6 / count v5, get-job-status)
-- read the mark at run time. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.d10_problem_is_final_v1(p_reason text, p_detail text)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $fn$
  SELECT CASE
    -- C-1201-16: a context code packed into ai_rejected is a data gap, unless a real decision code is in it too
    WHEN p_reason = 'ai_rejected'
      AND coalesce(p_detail, '') ~ '(SELECTED_BM_ARTICLE_REQUIRED|SELECTED_ARTICLE_DEFINITION_MISSING)'
      AND coalesce(p_detail, '') !~ '(NO_OWN_MEANING_FOR_POS|ONLY_OTHER_POS_KNOWN|NOT_A_FIXED_EXPRESSION|MEANING_UNKNOWN|AI_[A-Z_]*(REJECTED|MISMATCH|REQUIRED|RETURNED|MISSING|CHANGED_TO_NEW_MOON|INVALID|AMBIGUOUS|UNKNOWN|UNDETERMINED|AS_WORD))'
      THEN false
    WHEN p_reason IN ('ai_rejected', 'ai_example_rejected', 'ai_example_highlight', 'ai_main_sense_undetermined',
                      'pos_unconfirmed', 'example_reserve', 'TRANSLATION_REVIEW') THEN true
    -- raw review codes (problem cards: private.d10_ai_review_rejections_v1.reason) = D12 ENRICHMENT_REVIEW_CODES
    -- without the context codes (SELECTED_BM_ARTICLE_REQUIRED, SELECTED_ARTICLE_DEFINITION_MISSING: data, fixable)
    WHEN p_reason IN ('AI_POS_SENSE_REVIEW_REJECTED', 'AI_EXISTING_LANGUAGE_SENSE_MISMATCH', 'AI_SINGLE_TRANSLATION_REQUIRED',
                      'AI_NO_TRANSLATION_RETURNED', 'AI_REQUESTED_EXAMPLE_MISSING', 'AI_SOURCE_PERIOD_CHANGED_TO_NEW_MOON',
                      'AI_EXAMPLE_HIGHLIGHTS_INVALID', 'AI_EXPRESSION_OWN_DEFINITION_REQUIRED', 'AI_EXAMPLE_REVIEW_REJECTED',
                      'AI_SENSE_AMBIGUOUS', 'AI_SENSE_REF_UNKNOWN', 'AI_MAIN_SENSE_UNDETERMINED',
                      'AI_EXPRESSION_MEANING_AS_WORD') THEN true
    -- part of speech not confirmed (admission codes; get-job-status gate items carry them as the code)
    WHEN p_reason IN ('AMBIGUOUS_POS_WITHOUT_ARTICLE', 'CONFIRMED_ORDBOKENE_POS_CONFLICT', 'CONFIRMED_ARTICLE_POS_CONFLICT',
                      'unknown_pos_requires_review', 'POS_NOT_CONFIRMED_BY_FRESH_SOURCES') THEN true
    WHEN p_reason = 'not_confirmed' AND p_detail = 'unknown_pos_requires_review' THEN true
    ELSE false END
$fn$;

-- Check (read-only)
SELECT 'inn: context code only' AS part,
  public.d10_problem_is_final_v1('ai_rejected', 'authoritative_ai_fallback: SELECTED_BM_ARTICLE_REQUIRED')::text AS detail
UNION ALL SELECT 'refusal stays final',
  public.d10_problem_is_final_v1('ai_rejected', 'NO_OWN_MEANING_FOR_POS; SELECTED_BM_ARTICLE_REQUIRED')::text
UNION ALL SELECT 'review rejection stays final',
  public.d10_problem_is_final_v1('ai_rejected', 'AI_EXAMPLE_REVIEW_REJECTED')::text
UNION ALL SELECT 'job a6938b72: inn final now', coalesce((SELECT bool_or(p.is_final)::text
  FROM public.get_job_problem_items_v2('a6938b72-2042-457f-9da6-4529f348b7e0') p
  WHERE p.reason = 'ai_rejected' AND p.lemma = 'inn'), 'no row');
