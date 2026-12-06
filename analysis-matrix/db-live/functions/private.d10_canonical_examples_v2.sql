-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION private.d10_canonical_examples_v2(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- C-1127 v5 order: within a display group the example whose Ukrainian sentence renders the card's translation
  -- comes first (bort «геть»: «gå bort herifra! - іди геть звідси!» before «kaste bort - викидати»)
  SELECT DISTINCT ON (c.lexeme_id) c.lexeme_id, c.id, c.expression_id, c.language_code, c.example_text, c.translation_uk, c.source, c.enrichment_evidence
  FROM private.d10_card_example_candidates_v1(p_lexeme_ids) c
  WHERE c.display_priority IS NOT NULL
  ORDER BY c.lexeme_id, c.display_priority, CASE WHEN c.translated AND c.basis_value IS NOT NULL AND position(
        lower(left(split_part(split_part(btrim(c.basis_value), ',', 1), ' ', 1),
          greatest(3, length(split_part(split_part(btrim(c.basis_value), ',', 1), ' ', 1)) - 2)))
        IN lower(c.translation_uk)) > 0 THEN 0 ELSE 1 END,
    CASE c.source WHEN 'manual_verified' THEN -10 WHEN 'lexin' THEN 0 WHEN 'ai_fallback' THEN 10 ELSE 1 END,
    CASE WHEN c.source = 'ai_fallback' AND c.enrichment_evidence->'review'->>'status' = 'accepted' THEN 0 ELSE 1 END,
    c.updated_at DESC NULLS LAST, c.id
$function$
