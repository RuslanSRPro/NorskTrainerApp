-- 20261201220000_d10_c1201_08_final_problems_v1.sql  (C-1201-08, decided 01.12.2026)
-- "Final" (hopeless) problems are hidden behind a checkbox "Show final (N)" in the three lists (job window, job history,
-- problem cards); default off; they can always be shown again (a later analysis or evidence may change them).
-- ONE rule: public.d10_problem_is_final_v1(reason, detail). Final =
--  * a decision of the AI or of the reviewing model about the card: ai_rejected (incl. confirmed refusals
--    NO_OWN_MEANING_FOR_POS / ONLY_OTHER_POS_KNOWN / NOT_A_FIXED_EXPRESSION and MEANING_UNKNOWN), ai_example_rejected,
--    ai_example_highlight, ai_main_sense_undetermined; the raw review codes of the D12 list; TRANSLATION_REVIEW;
--  * no confirmed part of speech: pos_unconfirmed and the part-of-speech admission codes;
--  * spare examples (example_reserve: the main example is already translated);
--  * in the job list also the consequences (no translation / example) of a final decision of the same card.
-- Never final: failures (enrichment_error, step_skipped, check_incomplete), not processed, missing translation of a
-- reference card, unpublished expression cards, unknown Ordbokene labels, synonyms, not found / not confirmed units.
-- New versions only (v1 / v5 / count_v4 stay for the installed app): get_job_problem_items_v2, d10_problem_cards_v6,
-- d10_problem_cards_count_v5. Their grants are copied from the version they replace.
SET lock_timeout = '5s'; SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.d10_problem_is_final_v1(p_reason text, p_detail text)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $fn$
  SELECT CASE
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
GRANT EXECUTE ON FUNCTION public.d10_problem_is_final_v1(text, text) TO authenticated, service_role;

-- job report with the final mark (v1 unchanged; owner check stays in v1)
CREATE OR REPLACE FUNCTION public.get_job_problem_items_v2(p_job_id uuid)
RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid, is_final boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  WITH r AS MATERIALIZED (SELECT * FROM public.get_job_problem_items_v1(p_job_id)),
  roots AS (SELECT DISTINCT x.lexeme_id AS card FROM r x
            WHERE x.lexeme_id IS NOT NULL AND x.reason <> 'example_reserve' AND public.d10_problem_is_final_v1(x.reason, x.detail))
  SELECT r.lemma, r.kind, r.reason, r.detail, r.lexeme_id,
         public.d10_problem_is_final_v1(r.reason, r.detail)
         OR (r.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
             AND coalesce(r.detail, '') NOT LIKE 'reference card:%'
             AND EXISTS (SELECT 1 FROM roots WHERE roots.card = r.lexeme_id))
  FROM r ORDER BY r.reason, r.lemma;
END $fn$;

-- a problem card is final when its problem is a final decision about it (or it has no part of speech) and nothing
-- else is open (360 deferral, synonyms)
CREATE OR REPLACE FUNCTION private.d10_problem_card_is_final_v1(c private.d10_problem_cards_cache_v1)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, public, private AS $fn$
  SELECT (c.legacy OR (c.review_reason IS NOT NULL AND public.d10_problem_is_final_v1(c.review_reason, NULL)))
     AND NOT c.deferred_by_policy AND coalesce(c.synonym_status, '') NOT IN ('error', 'waiting', 'deferred')
$fn$;

CREATE OR REPLACE FUNCTION public.d10_problem_cards_v6(p_limit integer DEFAULT 300, p_offset integer DEFAULT 0,
  p_group text DEFAULT 'main', p_include_final boolean DEFAULT false)
RETURNS TABLE(lexeme_id uuid, lemma text, pos text, display_form text, homograph_key text, missing_translation boolean,
  missing_example boolean, review_reason text, legacy boolean, deferred_by_policy boolean, deferred_facets text[],
  synonym_status text, synonym_checked_at timestamp with time zone, no_translated_example boolean,
  untranslated_sentences boolean, is_final boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
 SELECT c.lexeme_id, c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example,
        c.review_reason, c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at,
        c.no_translated_example, c.untranslated_sentences, private.d10_problem_card_is_final_v1(c)
 FROM private.d10_problem_cards_cache_v1 c
 WHERE CASE WHEN p_group = 'sentences'
            THEN c.untranslated_sentences AND NOT (private.d10_problem_card_is_old_v1(c) OR c.no_translated_example)
            ELSE (private.d10_problem_card_is_old_v1(c) OR c.no_translated_example)
                 AND (coalesce(p_include_final, false) OR NOT private.d10_problem_card_is_final_v1(c)) END
 ORDER BY c.missing_translation DESC, (c.synonym_status = 'error') DESC NULLS LAST, c.no_translated_example DESC,
          c.lemma, c.lexeme_id
 LIMIT least(greatest(coalesce(p_limit, 300), 1), 1000) OFFSET greatest(coalesce(p_offset, 0), 0)
$fn$;

-- one scan: all cards of the group and how many of them are final (the checkbox shows "Show final (N)")
CREATE OR REPLACE FUNCTION public.d10_problem_cards_count_v5(p_group text DEFAULT 'main')
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
 SELECT jsonb_build_object('total', count(*)::integer,
   'final', CASE WHEN p_group = 'sentences' THEN 0 ELSE count(*) FILTER (WHERE private.d10_problem_card_is_final_v1(c))::integer END)
 FROM private.d10_problem_cards_cache_v1 c
 WHERE CASE WHEN p_group = 'sentences'
            THEN c.untranslated_sentences AND NOT (private.d10_problem_card_is_old_v1(c) OR c.no_translated_example)
            ELSE private.d10_problem_card_is_old_v1(c) OR c.no_translated_example END
$fn$;

-- grants: the same roles as the version each function replaces (nothing broader)
DO $$
DECLARE pair text[]; v_old regprocedure; v_new regprocedure; a record;
BEGIN
  FOREACH pair SLICE 1 IN ARRAY ARRAY[
    ['public.get_job_problem_items_v1(uuid)', 'public.get_job_problem_items_v2(uuid)'],
    ['public.d10_problem_cards_v5(integer,integer,text)', 'public.d10_problem_cards_v6(integer,integer,text,boolean)'],
    ['public.d10_problem_cards_count_v4(text)', 'public.d10_problem_cards_count_v5(text)']] LOOP
    v_old := pair[1]::regprocedure; v_new := pair[2]::regprocedure;
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', v_new);
    FOR a IN SELECT DISTINCT r.rolname FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
             JOIN pg_roles r ON r.oid = x.grantee
             WHERE p.oid = v_old AND x.privilege_type = 'EXECUTE' LOOP
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO %I', v_new, a.rolname);
    END LOOP;
    -- PUBLIC (grantee 0) on the old one means everybody
    IF EXISTS (SELECT 1 FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
               WHERE p.oid = v_old AND x.grantee = 0 AND x.privilege_type = 'EXECUTE') THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO PUBLIC', v_new);
    END IF;
  END LOOP;
END $$;

-- Check (read-only, light): grants equal to the old versions; how many problem cards are final now
SELECT 'grants v2 = v1' AS part,
  (SELECT string_agg(DISTINCT x.grantee::regrole::text, ',' ORDER BY x.grantee::regrole::text) FROM pg_proc p, aclexplode(p.proacl) x WHERE p.oid = 'public.get_job_problem_items_v2(uuid)'::regprocedure)
  || ' | ' || coalesce((SELECT string_agg(DISTINCT x.grantee::regrole::text, ',' ORDER BY x.grantee::regrole::text) FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x WHERE p.oid = 'public.get_job_problem_items_v1(uuid)'::regprocedure), '-') AS detail
UNION ALL
SELECT 'grants v6 = v5',
  (SELECT string_agg(DISTINCT x.grantee::regrole::text, ',' ORDER BY x.grantee::regrole::text) FROM pg_proc p, aclexplode(p.proacl) x WHERE p.oid = 'public.d10_problem_cards_v6(integer,integer,text,boolean)'::regprocedure)
  || ' | ' || coalesce((SELECT string_agg(DISTINCT x.grantee::regrole::text, ',' ORDER BY x.grantee::regrole::text) FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x WHERE p.oid = 'public.d10_problem_cards_v5(integer,integer,text)'::regprocedure), '-')
UNION ALL
SELECT 'problem cards main', public.d10_problem_cards_count_v5('main')::text;
