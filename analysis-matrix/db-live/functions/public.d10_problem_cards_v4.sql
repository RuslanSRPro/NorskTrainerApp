-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer, p_offset integer
CREATE OR REPLACE FUNCTION public.d10_problem_cards_v4(p_limit integer DEFAULT 300, p_offset integer DEFAULT 0)
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, display_form text, homograph_key text, missing_translation boolean, missing_example boolean, review_reason text, legacy boolean, deferred_by_policy boolean, deferred_facets text[], synonym_status text, synonym_checked_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
 SELECT c.lexeme_id, c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example,
        c.review_reason, c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at
 FROM private.d10_problem_cards_cache_v1 c
 WHERE private.d10_problem_card_is_old_v1(c)
 ORDER BY c.missing_translation DESC, (c.synonym_status = 'error') DESC NULLS LAST, c.lemma, c.lexeme_id
 LIMIT least(greatest(coalesce(p_limit, 300), 1), 1000) OFFSET greatest(coalesce(p_offset, 0), 0)
$function$
