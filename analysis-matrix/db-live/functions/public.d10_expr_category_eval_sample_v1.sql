-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_expr_category_eval_sample_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH base AS (
    SELECT e.id, e.lemma, e.expression_subtype::text AS subtype,
      coalesce(nullif(e.raw_sources->>'definition_preview', ''),
               nullif(e.raw_sources->'glosses'->0->>'gloss', ''),
               nullif(e.verification_evidence->>'definition_preview', '')) AS gloss,
      (SELECT string_agg(t.translation, '; ' ORDER BY t.language_code, t.translation)
       FROM (SELECT DISTINCT t.language_code, t.translation FROM public.entity_translations t
             WHERE t.expression_id = e.id AND t.language_code IN ('uk', 'en') LIMIT 4) t) AS translations,
      md5(e.id::text) AS ord
    FROM public.expression_catalog e
    WHERE nullif(btrim(e.lemma), '') IS NOT NULL
  ),
  picked AS (
    (SELECT *, subtype AS reference FROM base WHERE subtype = 'idiom' ORDER BY ord LIMIT 15)
    UNION ALL (SELECT *, subtype FROM base WHERE subtype = 'time_expression' ORDER BY ord LIMIT 10)
    UNION ALL (SELECT *, subtype FROM base WHERE subtype = 'conversation_phrase' ORDER BY ord LIMIT 8)
    UNION ALL (SELECT *, subtype FROM base WHERE subtype = 'discourse_marker' ORDER BY ord LIMIT 8)
    UNION ALL (SELECT *, subtype FROM base WHERE subtype = 'collocation' ORDER BY ord LIMIT 10)
    UNION ALL (SELECT *, subtype FROM base WHERE subtype = 'fixed_expression' AND lemma !~ '[\\./]' ORDER BY ord LIMIT 10)
    UNION ALL (SELECT *, 'suspect:particle_verb' FROM base WHERE subtype = 'particle_verb'
                 AND lemma !~* ' (inn|ut|opp|ned|fram|frem|av|på|an|til|bort|igjen|sammen|over|unna|vekk|tilbake|rundt|innom|gjennom|forbi|etter|med|om)$'
               ORDER BY ord LIMIT 9)
    UNION ALL (SELECT *, NULL FROM base WHERE subtype IN ('ordbokene_sub_article', 'naob_expression') AND gloss IS NOT NULL
               ORDER BY ord LIMIT 20)
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', id, 'lemma', lemma, 'reference', reference,
           'gloss', left(gloss, 300), 'translations', left(translations, 200)) ORDER BY ord), '[]'::jsonb)
  FROM picked
$function$
