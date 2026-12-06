-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.get_lexeme360_candidate_display_v1(p_lexeme_id uuid)
 RETURNS TABLE(id uuid, lemma text, expression_subtype text, status text, lexeme_id uuid, translation_uk text, translation_en text, example_text text, example_translation_uk text, verification_reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
WITH base AS MATERIALIZED (
  SELECT c.id,c.lemma,c.expression_subtype,c.status,e.lexeme_id
  FROM public.get_lexeme360_candidate_expressions_v2(p_lexeme_id) c
  JOIN public.expression_catalog e ON e.id=c.id /* C-1201-05: never the opened card itself */ WHERE e.lexeme_id IS DISTINCT FROM p_lexeme_id
), own_ranked AS (
  SELECT b.id,tr.language_code,
    coalesce(nullif(btrim(tr.canonical_translation),''),btrim(tr.translation)) AS translation,
    row_number() OVER (PARTITION BY b.id,tr.language_code ORDER BY
      CASE lower(coalesce(tr.source,'')) WHEN 'manual_verified' THEN 1
        WHEN 'lexin' THEN 2 WHEN 'ai_fallback' THEN 3 ELSE 9 END,
      coalesce(tr.entry_order,999999),coalesce(tr.sense_rank,999),
      coalesce(tr.translation_rank,999),tr.id) AS rank
  FROM base b JOIN public.entity_translations tr ON tr.expression_id=b.id
  WHERE b.lexeme_id IS NULL AND tr.lexeme_id IS NULL
    AND tr.language_code IN ('uk','en')
    AND tr.translation_type IN ('primary','expression_primary')
    AND nullif(btrim(tr.translation),'') IS NOT NULL
)
SELECT b.id,b.lemma,b.expression_subtype,b.status,b.lexeme_id,
  coalesce(canonical.translation_uk,
    (SELECT o.translation FROM own_ranked o WHERE o.id=b.id AND o.language_code='uk' AND o.rank=1)),
  coalesce(canonical.translation_en,
    (SELECT o.translation FROM own_ranked o WHERE o.id=b.id AND o.language_code='en' AND o.rank=1)),
  ex.example_text,ex.translation_uk,
  CASE
    WHEN b.status IN ('ready','verified','active') THEN 'verified'
    WHEN b.lexeme_id IS NOT NULL THEN 'linked_to_verified_lexeme'
    ELSE 'awaiting_source_verification'
  END
FROM base b
LEFT JOIN LATERAL (
  SELECT max(t.translation) FILTER (WHERE t.language_code='uk') AS translation_uk,
    max(t.translation) FILTER (WHERE t.language_code='en') AS translation_en
  FROM public.get_canonical_lexeme_translations_v1(
    CASE WHEN b.lexeme_id IS NULL THEN '{}'::uuid[] ELSE ARRAY[b.lexeme_id] END) t
) canonical ON true
LEFT JOIN LATERAL (
  SELECT e.example_text,e.translation_uk FROM public.entity_examples e
  WHERE e.expression_id=b.id AND e.language_code='nb'
    AND e.example_text ~ '[[:alpha:]]'
    AND e.example_text !~* '^[[:space:]]*(https?://|<)'
  ORDER BY (CASE WHEN e.source='ai_fallback' THEN 10 ELSE 0 END)
    +(CASE WHEN e.translation_uk ~ '[[:alpha:]]'
      AND e.translation_uk !~* '^[[:space:]]*(https?://|<)' THEN 0 ELSE 2 END),e.id
  LIMIT 1
) ex ON true
ORDER BY b.lemma,b.id;
$function$
