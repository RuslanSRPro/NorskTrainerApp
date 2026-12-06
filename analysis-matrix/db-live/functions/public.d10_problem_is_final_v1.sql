-- live definition (pg_get_functiondef), overloads: 1

-- args: p_reason text, p_detail text
CREATE OR REPLACE FUNCTION public.d10_problem_is_final_v1(p_reason text, p_detail text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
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
$function$
