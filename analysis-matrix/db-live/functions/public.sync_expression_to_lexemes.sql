-- live definition (pg_get_functiondef), overloads: 1

-- args: expr_id uuid
CREATE OR REPLACE FUNCTION public.sync_expression_to_lexemes(expr_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
AS $function$
DECLARE
  e expression_catalog%rowtype;
  new_lexeme_id uuid;
  v_verification verification_status;
  v_subtype expression_subtype;
  v_identity text;
BEGIN
  SELECT * INTO e FROM expression_catalog WHERE id = expr_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expression not found: %', expr_id; END IF;

  -- Identity comes from the whole expression, independently of its dictionary source.
  v_identity := public.d10_expression_lemma_identity_v1(e.lemma);
  IF v_identity = '' THEN RAISE EXCEPTION 'EXPRESSION_IDENTITY_EMPTY'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('expression-lexeme:' || v_identity, 0));
  SELECT l.id INTO new_lexeme_id FROM public.lexemes l
  WHERE l.pos = 'expression' AND coalesce(l.homograph_key,'') = ''
    AND public.d10_expression_lemma_identity_v1(l.lemma) = v_identity
  AND public.d10_server_canonical_card_id_v1(l.id)=l.id
  ORDER BY (l.id = public.d10_server_canonical_card_id_v1(e.lexeme_id)) DESC, (coalesce(l.dictionary_status,'active')='active') DESC, l.created_at, l.id
  LIMIT 1;
  IF new_lexeme_id IS NOT NULL THEN
    -- Rename a sole legacy spelling in place: its progress and identity stay intact.
    UPDATE public.lexemes SET lemma = v_identity WHERE id = new_lexeme_id;
  END IF;

  v_verification := CASE
    WHEN e.verification IN ('verified_authoritative','verified_multi_source','verified_dictionary','verified_manual','manual_approved')
      THEN 'verified_dictionary'::verification_status
    ELSE 'ai_candidate'::verification_status
  END;

  BEGIN
    v_subtype := COALESCE(e.expression_subtype, 'fixed_expression')::expression_subtype;
  EXCEPTION WHEN invalid_text_representation THEN
    v_subtype := 'fixed_expression'::expression_subtype;
  END;

  INSERT INTO lexemes (
    lemma, pos, display_form,
    translation_ua, translation_en, example, notes,
    cefr, frequency_rank, frequency_level, frequency_source,
    source, verification, status, enrichment_status
  )
  VALUES (
    v_identity, 'expression', coalesce(nullif(e.display_form,''),e.lemma),
    e.translation_ua, e.translation_en, e.example, e.notes_ua,
    e.cefr::cefr_level,
    e.frequency_rank, e.frequency_level, 'expression_catalog',
    CASE
      WHEN e.source_naob       THEN 'NAOB'
      WHEN e.source_wiktionary THEN 'Wiktionary'
      WHEN e.source_gemini     THEN 'Gemini bulk'
      ELSE 'expression_catalog'
    END,
    v_verification,
    'New'::record_status,
    'ai_candidate'
  )
  ON CONFLICT (lemma, pos, homograph_key) DO UPDATE SET
    translation_ua  = COALESCE(NULLIF(lexemes.translation_ua,''), EXCLUDED.translation_ua),
    translation_en  = COALESCE(NULLIF(lexemes.translation_en,''), EXCLUDED.translation_en),
    example         = COALESCE(NULLIF(lexemes.example,''),         EXCLUDED.example),
    cefr            = COALESCE(lexemes.cefr,            EXCLUDED.cefr),
    frequency_level = COALESCE(lexemes.frequency_level, EXCLUDED.frequency_level),
    verification    = EXCLUDED.verification
  RETURNING id INTO new_lexeme_id;

  INSERT INTO expression_data (lexeme_id, expression_subtype)
  VALUES (new_lexeme_id, v_subtype)
  ON CONFLICT (lexeme_id) DO UPDATE SET
    expression_subtype = EXCLUDED.expression_subtype;

  UPDATE expression_catalog
  SET lexeme_id = new_lexeme_id, updated_at = now()
  WHERE id = expr_id;

  RETURN new_lexeme_id;
END;
$function$
