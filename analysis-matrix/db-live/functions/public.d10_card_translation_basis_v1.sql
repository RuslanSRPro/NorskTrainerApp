-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_card_translation_basis_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, language_code text, translation_id uuid, value text, source text, entry_id text, sense_ref text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH shown AS MATERIALIZED (SELECT * FROM public.get_canonical_lexeme_translations_v1(p_lexeme_ids))
  SELECT scoped.id, b.language_code, b.id, b.value, b.source, b.entry_id, b.sense_ref
  FROM (SELECT DISTINCT u.id FROM unnest(p_lexeme_ids) AS u(id)) requested
  JOIN public.lexemes scoped ON scoped.id = requested.id
  CROSS JOIN (VALUES ('uk'), ('en')) lang(code)
  JOIN LATERAL (
    SELECT t.id, s.language_code::text, t.source::text, t.source_entry_id::text AS entry_id,
      coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation)) AS value,
      coalesce(t.enrichment_evidence->>'sense_ref',t.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}') AS sense_ref
    FROM (
      -- C-1127 (speed, same rows): the card's own rows and the rows of its catalog entries as two indexed branches
      -- (was one OR with an EXISTS per row: every expression translation was read for every card)
      SELECT t1.* FROM public.entity_translations t1 WHERE t1.lexeme_id = scoped.id AND t1.expression_id IS NULL
      UNION ALL
      SELECT t2.* FROM public.expression_catalog x JOIN public.entity_translations t2 ON t2.expression_id = x.id
      WHERE x.lexeme_id = scoped.id AND t2.lexeme_id IS NULL
    ) t JOIN shown s ON s.lexeme_id=scoped.id AND s.language_code=t.language_code
    WHERE s.language_code = lang.code
      AND t.translation_type IN ('primary','expression_primary')
      AND nullif(btrim(t.translation),'') IS NOT NULL
      AND (s.translation=coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))
        OR left(s.translation,length(coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation)))+2)=coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))||', ')
    ORDER BY CASE t.source WHEN 'manual_verified' THEN 0 WHEN 'lexin' THEN 1 WHEN 'ai_fallback' THEN 2 ELSE 9 END,
      length(coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))) DESC,t.translation_rank,t.id
    LIMIT 1
  ) b ON true
$function$
