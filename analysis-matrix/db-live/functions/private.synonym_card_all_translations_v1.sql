-- live definition (pg_get_functiondef), overloads: 1

-- args: p_type text, p_id uuid
CREATE OR REPLACE FUNCTION private.synonym_card_all_translations_v1(p_type text, p_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH card AS (SELECT CASE WHEN p_type = 'expression' THEN (SELECT x.lexeme_id FROM public.expression_catalog x WHERE x.id = p_id) ELSE p_id END AS id),
  rows AS (
    SELECT t.language_code AS lang, btrim(coalesce(nullif(btrim(t.canonical_translation), ''), t.translation)) AS tr, t.source,
      coalesce(t.sense_rank, 999) AS sr, coalesce(t.translation_rank, 999) AS trk, t.id
    FROM public.entity_translations t, card
    WHERE t.lexeme_id = card.id AND t.expression_id IS NULL
      AND t.language_code IN ('uk', 'en') AND t.translation_type IN ('primary', 'expression_primary')
      AND nullif(btrim(t.translation), '') IS NOT NULL
    UNION ALL
    SELECT t.language_code, btrim(coalesce(nullif(btrim(t.canonical_translation), ''), t.translation)), t.source,
      coalesce(t.sense_rank, 999), coalesce(t.translation_rank, 999), t.id
    FROM public.expression_catalog x JOIN card ON x.lexeme_id = card.id
    JOIN public.entity_translations t ON t.expression_id = x.id AND t.lexeme_id IS NULL
    WHERE t.language_code IN ('uk', 'en') AND t.translation_type IN ('primary', 'expression_primary')
      AND nullif(btrim(t.translation), '') IS NOT NULL
  ), kept AS (
    SELECT r.* FROM rows r
    WHERE r.source IS DISTINCT FROM 'ai_fallback'
       OR NOT EXISTS (SELECT 1 FROM rows o WHERE o.lang = r.lang AND o.source IS DISTINCT FROM 'ai_fallback')
  ), dedup AS (
    SELECT DISTINCT ON (lang, lower(tr)) lang, tr, (source = 'ai_fallback') AS ai, sr, trk, id FROM kept
    ORDER BY lang, lower(tr), (source = 'ai_fallback'), sr, trk, id
  )
  SELECT jsonb_build_object(
    'uk', coalesce((SELECT jsonb_agg(tr ORDER BY ai, sr, trk, id) FROM dedup WHERE lang = 'uk'), '[]'::jsonb),
    'en', coalesce((SELECT jsonb_agg(tr ORDER BY ai, sr, trk, id) FROM dedup WHERE lang = 'en'), '[]'::jsonb),
    'card', (SELECT id FROM card));
$function$
