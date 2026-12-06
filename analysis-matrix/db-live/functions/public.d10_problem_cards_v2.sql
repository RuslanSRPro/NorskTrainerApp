-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.d10_problem_cards_v2(p_limit integer DEFAULT 300)
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, display_form text, homograph_key text, missing_translation boolean, missing_example boolean, review_reason text, legacy boolean, deferred_by_policy boolean, deferred_facets text[])
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH base AS (
    SELECT * FROM public.d10_problem_cards_v1(1000)
  ), deferred AS (
    SELECT d.lexeme_id, d.facets, l.lemma, l.pos, l.display_form, coalesce(l.homograph_key, '') AS homograph_key,
      l.created_at
    FROM private.d10_deferred_enrichment_v1 d
    JOIN public.lexemes l ON l.id = d.lexeme_id
    WHERE l.is_learning_lexeme
  ), merged AS (
    SELECT b.lexeme_id, b.lemma, b.pos, b.display_form, b.homograph_key, b.missing_translation,
      b.missing_example, b.review_reason, b.legacy, (d.lexeme_id IS NOT NULL) AS deferred_by_policy,
      d.facets AS deferred_facets, 0 AS grp
    FROM base b LEFT JOIN deferred d ON d.lexeme_id = b.lexeme_id
    UNION ALL
    SELECT d.lexeme_id, d.lemma, d.pos, d.display_form, d.homograph_key, false, false, NULL::text,
      false, true, d.facets, 1
    FROM deferred d
    WHERE NOT EXISTS (SELECT 1 FROM base b WHERE b.lexeme_id = d.lexeme_id)
  )
  SELECT lexeme_id, lemma, pos, display_form, homograph_key, missing_translation, missing_example,
    review_reason, legacy, deferred_by_policy, deferred_facets
  FROM merged
  ORDER BY grp, missing_translation DESC, legacy, lemma, lexeme_id
  LIMIT least(greatest(coalesce(p_limit, 300), 1), 1000);
$function$
