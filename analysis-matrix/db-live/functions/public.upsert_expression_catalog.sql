-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lemma text, p_display_form text, p_expression_subtype text, p_translation_ua text, p_translation_en text, p_example text, p_notes_ua text, p_cefr text, p_frequency_level text, p_frequency_rank integer, p_source text, p_source_url text, p_raw_json jsonb, p_verification text
CREATE OR REPLACE FUNCTION public.upsert_expression_catalog(p_lemma text, p_display_form text DEFAULT NULL::text, p_expression_subtype text DEFAULT NULL::text, p_translation_ua text DEFAULT NULL::text, p_translation_en text DEFAULT NULL::text, p_example text DEFAULT NULL::text, p_notes_ua text DEFAULT NULL::text, p_cefr text DEFAULT NULL::text, p_frequency_level text DEFAULT NULL::text, p_frequency_rank integer DEFAULT NULL::integer, p_source text DEFAULT 'gemini_bulk'::text, p_source_url text DEFAULT NULL::text, p_raw_json jsonb DEFAULT '{}'::jsonb, p_verification text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
DECLARE
  key text;
  expr_id uuid;
BEGIN
  key := normalize_expression_key(COALESCE(p_lemma, p_display_form));

  INSERT INTO expression_catalog (
    lemma, display_form, normalized_key, expression_subtype,
    translation_ua, translation_en, example, notes_ua,
    cefr, frequency_level, frequency_rank,
    source_naob, source_wiktionary, source_gemini, source_ordbokene, source_manual,
    source_urls, raw_sources, verification
  )
  VALUES (
    p_lemma,
    COALESCE(p_display_form, p_lemma),
    key,
    p_expression_subtype,
    p_translation_ua, p_translation_en, p_example, p_notes_ua,
    p_cefr, p_frequency_level, p_frequency_rank,
    p_source = 'naob',
    p_source = 'wiktionary',
    p_source IN ('gemini', 'gemini_bulk'),
    p_source = 'ordbokene',
    p_source = 'manual',
    CASE WHEN p_source_url IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(p_source_url) END,
    jsonb_build_object(p_source, COALESCE(p_raw_json, '{}'::jsonb)),
    COALESCE(p_verification,
      CASE
        WHEN p_source IN ('naob','wiktionary') THEN 'verified_dictionary'
        WHEN p_source = 'manual' THEN 'verified_manual'
        ELSE 'ai_candidate'
      END
    )
  )
  ON CONFLICT (normalized_key) DO UPDATE SET
    translation_ua     = COALESCE(NULLIF(expression_catalog.translation_ua,''),  EXCLUDED.translation_ua),
    translation_en     = COALESCE(NULLIF(expression_catalog.translation_en,''),  EXCLUDED.translation_en),
    example            = COALESCE(NULLIF(expression_catalog.example,''),          EXCLUDED.example),
    notes_ua           = COALESCE(NULLIF(expression_catalog.notes_ua,''),         EXCLUDED.notes_ua),
    cefr               = COALESCE(expression_catalog.cefr,             EXCLUDED.cefr),
    frequency_level    = COALESCE(expression_catalog.frequency_level,  EXCLUDED.frequency_level),
    source_naob        = expression_catalog.source_naob       OR EXCLUDED.source_naob,
    source_wiktionary  = expression_catalog.source_wiktionary OR EXCLUDED.source_wiktionary,
    source_gemini      = expression_catalog.source_gemini     OR EXCLUDED.source_gemini,
    source_ordbokene   = expression_catalog.source_ordbokene  OR EXCLUDED.source_ordbokene,
    source_manual      = expression_catalog.source_manual     OR EXCLUDED.source_manual,
    source_urls        = COALESCE(expression_catalog.source_urls, '[]'::jsonb) || COALESCE(EXCLUDED.source_urls, '[]'::jsonb),
    raw_sources        = COALESCE(expression_catalog.raw_sources, '{}'::jsonb) || COALESCE(EXCLUDED.raw_sources, '{}'::jsonb),
    updated_at         = now()
  RETURNING id INTO expr_id;

  PERFORM recompute_expression_score(expr_id);
  RETURN expr_id;
END;
$function$
