-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer, p_offset integer, p_group text, p_include_final boolean
CREATE OR REPLACE FUNCTION public.d10_problem_cards_v6(p_limit integer DEFAULT 300, p_offset integer DEFAULT 0, p_group text DEFAULT 'main'::text, p_include_final boolean DEFAULT false)
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, display_form text, homograph_key text, missing_translation boolean, missing_example boolean, review_reason text, legacy boolean, deferred_by_policy boolean, deferred_facets text[], synonym_status text, synonym_checked_at timestamp with time zone, no_translated_example boolean, untranslated_sentences boolean, is_final boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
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
$function$
