-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION public.get_lexeme_translation_approx_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, language_code text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT DISTINCT t.lexeme_id, t.language_code
  FROM public.entity_translations t
  WHERE t.lexeme_id = ANY (coalesce(p_lexeme_ids, '{}'::uuid[]))
    AND t.expression_id IS NULL
    AND t.language_code IN ('uk', 'en')
    AND t.source = 'ai_fallback'
    AND t.translation_type = 'primary'
    -- C-1116-09 (G7): or an old AI translation that today's review did not confirm (kept, marked unconfirmed)
    AND (t.enrichment_evidence->>'status' = 'ai_reviewed_no_article' OR t.enrichment_evidence ? 'g7_unconfirmed')
    AND nullif(btrim(t.translation), '') IS NOT NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.entity_translations o
      WHERE o.lexeme_id = t.lexeme_id
        AND o.expression_id IS NULL
        AND o.language_code = t.language_code
        AND o.translation_type IN ('primary', 'expression_primary')
        AND o.source IS DISTINCT FROM 'ai_fallback'
        AND nullif(btrim(o.translation), '') IS NOT NULL
    )
  UNION
  SELECT e.lexeme_id, t.language_code
  FROM public.expression_catalog e
  JOIN public.entity_translations t ON t.expression_id = e.id AND t.lexeme_id IS NULL
  WHERE e.lexeme_id = ANY (coalesce(p_lexeme_ids, '{}'::uuid[]))
    AND t.language_code IN ('uk', 'en')
    AND t.translation_type IN ('primary', 'expression_primary')
    AND t.enrichment_evidence->>'expression_review_version' = 'd10_expression_review_v2'
    AND t.enrichment_evidence->'review'->>'status' = 'accepted'
    AND (t.enrichment_evidence->>'status' = 'ai_reviewed_no_definition' OR t.enrichment_evidence ? 'g7_unconfirmed')
    AND nullif(btrim(t.translation), '') IS NOT NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.expression_catalog e2
      JOIN public.entity_translations o ON o.expression_id = e2.id AND o.lexeme_id IS NULL
      WHERE e2.lexeme_id = e.lexeme_id
        AND o.language_code = t.language_code
        AND o.translation_type IN ('primary', 'expression_primary')
        AND o.enrichment_evidence->>'expression_review_version' = 'd10_expression_review_v2'
        AND o.enrichment_evidence->'review'->>'status' = 'accepted'
        AND o.enrichment_evidence->>'status' IS DISTINCT FROM 'ai_reviewed_no_definition'
        AND NOT (o.enrichment_evidence ? 'g7_unconfirmed')
        AND nullif(btrim(o.translation), '') IS NOT NULL
    );
$function$
