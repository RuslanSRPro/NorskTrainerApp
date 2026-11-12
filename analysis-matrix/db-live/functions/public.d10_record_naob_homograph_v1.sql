-- live definition (pg_get_functiondef), overloads: 

-- args: p_main_lexeme_id uuid, p_slug text, p_decision text, p_hgno integer, p_definition text, p_evidence jsonb, p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_record_naob_homograph_v1(p_main_lexeme_id uuid, p_slug text, p_decision text, p_hgno integer, p_definition text, p_evidence jsonb, p_job_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_main public.lexemes%rowtype;
  v_row record;
  v_card uuid;
  v_key text;
  n integer;
BEGIN
  SELECT * INTO v_main FROM public.lexemes WHERE id = p_main_lexeme_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'NAOB_HOMOGRAPH_MAIN_NOT_FOUND'; END IF;
  IF coalesce(v_main.homograph_key, '') <> '' OR v_main.pos IS DISTINCT FROM 'noun' THEN
    RAISE EXCEPTION 'NAOB_HOMOGRAPH_MAIN_INVALID';
  END IF;
  IF EXISTS (SELECT 1 FROM public.lexeme_form_display_v2 f WHERE f.lexeme_id = p_main_lexeme_id) THEN
    RAISE EXCEPTION 'NAOB_HOMOGRAPH_MAIN_HAS_ORDBOKENE_FORMS';
  END IF;
  IF p_decision NOT IN ('main_article', 'r9_card', 'r8_same_forms', 'skipped') THEN
    RAISE EXCEPTION 'NAOB_HOMOGRAPH_DECISION_INVALID';
  END IF;
  IF p_slug IS NULL OR p_slug !~ '^[A-Za-z0-9%._-]+$' THEN
    RAISE EXCEPTION 'NAOB_HOMOGRAPH_SLUG_INVALID';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('d10_naob_homograph:' || p_main_lexeme_id::text, 0));

  -- the same article decided before: its card (idempotent)
  SELECT * INTO v_row FROM private.d10_naob_homograph_cards_v1 c
  WHERE c.main_lexeme_id = p_main_lexeme_id AND c.slug = p_slug;
  IF FOUND THEN
    RETURN v_row.card_lexeme_id;
  END IF;

  IF p_decision = 'main_article' THEN
    IF EXISTS (SELECT 1 FROM private.d10_naob_homograph_cards_v1 c
               WHERE c.main_lexeme_id = p_main_lexeme_id AND c.decision = 'main_article') THEN
      RAISE EXCEPTION 'NAOB_HOMOGRAPH_MAIN_ALREADY_BOUND';
    END IF;
    v_card := p_main_lexeme_id;
  ELSIF p_decision = 'r9_card' THEN
    IF to_regclass('public.lexemes_lemma_pos_unique') IS NOT NULL THEN
      RAISE EXCEPTION 'HOMOGRAPH_CARDS_NOT_ENABLED';
    END IF;
    -- next free Roman key of this lemma and part of speech (II, III, ...)
    FOR n IN 2..10 LOOP
      v_key := public.d10_roman_v1(n);
      EXIT WHEN NOT EXISTS (SELECT 1 FROM public.lexemes l
                            WHERE l.lemma = v_main.lemma AND l.pos = v_main.pos AND l.homograph_key = v_key);
      v_key := NULL;
    END LOOP;
    IF v_key IS NULL THEN RAISE EXCEPTION 'NAOB_HOMOGRAPH_NO_FREE_KEY'; END IF;
    INSERT INTO public.lexemes (lemma, pos, homograph_key, display_form, source,
      dictionary_status, is_learning_lexeme, status,
      verification_status, verification_tier, source_verified,
      verification_evidence, verification_version, last_verification_run)
    VALUES (v_main.lemma, v_main.pos, v_key, CASE WHEN v_main.pos = 'verb' THEN 'å ' || v_main.lemma ELSE v_main.lemma END, 'd10_naob_homograph_card',
      'active', true, 'New',
      v_main.verification_status, v_main.verification_tier, v_main.source_verified,
      v_main.verification_evidence, v_main.verification_version, 'd10-naob-homograph-card-v1')
    RETURNING id INTO v_card;
  END IF;

  INSERT INTO private.d10_naob_homograph_cards_v1 (
    main_lexeme_id, slug, decision, hgno, card_lexeme_id, definition, evidence, job_id)
  VALUES (p_main_lexeme_id, p_slug, p_decision, p_hgno, v_card,
    nullif(left(btrim(coalesce(p_definition, '')), 1000), ''), coalesce(p_evidence, '{}'::jsonb), p_job_id);

  RETURN v_card;
END
$function$
