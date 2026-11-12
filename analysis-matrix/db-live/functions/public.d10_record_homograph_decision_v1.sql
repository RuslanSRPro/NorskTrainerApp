-- live definition (pg_get_functiondef), overloads: 

-- args: p_main_lexeme_id uuid, p_article_id bigint, p_decision text, p_hgno integer, p_job_id uuid, p_evidence jsonb
CREATE OR REPLACE FUNCTION public.d10_record_homograph_decision_v1(p_main_lexeme_id uuid, p_article_id bigint, p_decision text, p_hgno integer, p_job_id uuid, p_evidence jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_main public.lexemes%rowtype;
  v_key text;
  v_card uuid;
  v_existing record;
BEGIN
  SELECT * INTO v_main FROM public.lexemes WHERE id = p_main_lexeme_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'HOMOGRAPH_MAIN_NOT_FOUND'; END IF;
  IF v_main.homograph_key <> '' OR v_main.pos NOT IN ('verb', 'noun', 'adjective', 'determiner') THEN
    RAISE EXCEPTION 'HOMOGRAPH_MAIN_INVALID';
  END IF;
  IF p_decision NOT IN ('r9_card', 'r8_same_forms', 'main_article', 'skipped') THEN
    RAISE EXCEPTION 'HOMOGRAPH_DECISION_INVALID';
  END IF;

  -- article already owned by a card of this lemma + POS: return it
  SELECT b.lexeme_id INTO v_card
  FROM private.authoritative_morphology_article_bindings_v2 b
  JOIN public.lexemes l ON l.id = b.lexeme_id
  WHERE b.article_id = p_article_id AND b.is_active AND l.lemma = v_main.lemma AND l.pos = v_main.pos
  LIMIT 1;

  IF p_decision = 'r9_card' AND v_card IS NULL THEN
    IF to_regclass('public.lexemes_lemma_pos_unique') IS NOT NULL THEN
      RAISE EXCEPTION 'HOMOGRAPH_CARDS_NOT_ENABLED';
    END IF;
    v_key := public.d10_roman_v1(p_hgno);
    IF v_key IS NULL THEN RAISE EXCEPTION 'HOMOGRAPH_HGNO_INVALID: %', p_hgno; END IF;
    SELECT l.id INTO v_card FROM public.lexemes l
    WHERE l.lemma = v_main.lemma AND l.pos = v_main.pos AND l.homograph_key = v_key;
    IF v_card IS NULL THEN
      INSERT INTO public.lexemes (lemma, pos, homograph_key, display_form, source,
        dictionary_status, is_learning_lexeme, status)
      VALUES (v_main.lemma, v_main.pos, v_key, CASE WHEN v_main.pos = 'verb' THEN 'å ' || v_main.lemma ELSE v_main.lemma END, 'd10_homograph_card',
        'active', true, 'New')
      RETURNING id INTO v_card;
    END IF;
    INSERT INTO private.authoritative_morphology_article_bindings_v2 (
      lexeme_id, dictionary_code, article_id, normalized_lemma, pos,
      evidence_ids, provider_version, evidence)
    VALUES (v_card, 'bm', p_article_id, lower(btrim(v_main.lemma)), v_main.pos,
      ARRAY['ordbokene:bm:' || p_article_id::text, 'd10:homograph-card:' || v_key],
      'd10-homograph-card/v1',
      jsonb_build_object('decision', 'r9_second_card', 'mainLexemeId', p_main_lexeme_id,
        'homographKey', v_key, 'hgno', p_hgno, 'jobId', p_job_id) || coalesce(p_evidence, '{}'::jsonb))
    ON CONFLICT DO NOTHING;
  ELSIF p_decision = 'main_article' AND v_card IS NULL THEN
    IF cardinality(public.d10_lexeme_article_ids_v1(p_main_lexeme_id)) > 0 THEN
      RAISE EXCEPTION 'HOMOGRAPH_MAIN_ALREADY_HAS_ARTICLE';
    END IF;
    INSERT INTO private.authoritative_morphology_article_bindings_v2 (
      lexeme_id, dictionary_code, article_id, normalized_lemma, pos,
      evidence_ids, provider_version, evidence)
    VALUES (p_main_lexeme_id, 'bm', p_article_id, lower(btrim(v_main.lemma)), v_main.pos,
      ARRAY['ordbokene:bm:' || p_article_id::text, 'd10:homograph-main-article'],
      'd10-homograph-card/v1',
      jsonb_build_object('decision', 'main_card_article', 'hgno', p_hgno, 'jobId', p_job_id)
        || coalesce(p_evidence, '{}'::jsonb))
    ON CONFLICT DO NOTHING;
    v_card := p_main_lexeme_id;
  END IF;

  INSERT INTO private.d10_homograph_article_decisions_v1 (
    main_lexeme_id, article_id, decision, hgno, card_lexeme_id, job_id, evidence)
  VALUES (p_main_lexeme_id, p_article_id, p_decision, p_hgno,
    CASE WHEN p_decision IN ('r9_card', 'main_article') THEN v_card END, p_job_id,
    coalesce(p_evidence, '{}'::jsonb))
  ON CONFLICT (main_lexeme_id, dictionary_code, article_id) DO NOTHING;

  RETURN CASE WHEN p_decision IN ('r9_card', 'main_article') THEN v_card END;
END
$function$
