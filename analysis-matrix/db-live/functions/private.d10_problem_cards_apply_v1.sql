-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ids uuid[]
CREATE OR REPLACE FUNCTION private.d10_problem_cards_apply_v1(p_ids uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_n integer := 0;
BEGIN
  IF p_ids IS NULL OR cardinality(p_ids) = 0 THEN RETURN 0; END IF;
  WITH n AS MATERIALIZED (
    SELECT * FROM private.d10_problem_cards_chunk_v3(p_ids)
  ), del AS (
    DELETE FROM private.d10_problem_cards_cache_v1 c
    WHERE c.lexeme_id = ANY (p_ids) AND NOT EXISTS (SELECT 1 FROM n WHERE n.lexeme_id = c.lexeme_id)
    RETURNING 1
  ), up AS (
    INSERT INTO private.d10_problem_cards_cache_v1 AS c (lexeme_id, lemma, pos, display_form, homograph_key,
      missing_translation, missing_example, review_reason, legacy, deferred_by_policy, deferred_facets,
      synonym_status, synonym_checked_at, no_translated_example, untranslated_sentences, refreshed_at)
    SELECT n.lexeme_id, n.lemma, n.pos, n.display_form, n.homograph_key, n.missing_translation, n.missing_example,
      n.review_reason, n.legacy, n.deferred_by_policy, n.deferred_facets, n.synonym_status, n.synonym_checked_at,
      n.no_translated_example, n.untranslated_sentences, now()
    FROM n
    ON CONFLICT (lexeme_id) DO UPDATE SET
      lemma = excluded.lemma, pos = excluded.pos, display_form = excluded.display_form,
      homograph_key = excluded.homograph_key, missing_translation = excluded.missing_translation,
      missing_example = excluded.missing_example, review_reason = excluded.review_reason, legacy = excluded.legacy,
      deferred_by_policy = excluded.deferred_by_policy, deferred_facets = excluded.deferred_facets,
      synonym_status = excluded.synonym_status, synonym_checked_at = excluded.synonym_checked_at,
      no_translated_example = excluded.no_translated_example, untranslated_sentences = excluded.untranslated_sentences,
      refreshed_at = excluded.refreshed_at
    WHERE (c.lemma, c.pos, c.display_form, c.homograph_key, c.missing_translation, c.missing_example, c.review_reason,
           c.legacy, c.deferred_by_policy, c.deferred_facets, c.synonym_status, c.synonym_checked_at,
           c.no_translated_example, c.untranslated_sentences)
      IS DISTINCT FROM
          (excluded.lemma, excluded.pos, excluded.display_form, excluded.homograph_key, excluded.missing_translation,
           excluded.missing_example, excluded.review_reason, excluded.legacy, excluded.deferred_by_policy,
           excluded.deferred_facets, excluded.synonym_status, excluded.synonym_checked_at,
           excluded.no_translated_example, excluded.untranslated_sentences)
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM del) + (SELECT count(*) FROM up) INTO v_n;
  RETURN v_n;
END
$function$
