SET statement_timeout='15s'; SET lock_timeout='5s';
DO $guard$ DECLARE d text; BEGIN
d:=replace(pg_get_functiondef('public.d10_record_homograph_decision_v1(uuid,bigint,text,integer,uuid,jsonb)'::regprocedure),chr(13),'');
IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_record_homograph_decision_v1(p_main_lexeme_id uuid, p_article_id bigint, p_decision text, p_hgno integer, p_job_id uuid, p_evidence jsonb)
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
  v_r9_owner uuid;      -- C-1113-22: active R9 card that owns this article
  v_link record;
BEGIN
  SELECT * INTO v_main FROM public.lexemes WHERE id = p_main_lexeme_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'HOMOGRAPH_MAIN_NOT_FOUND'; END IF;
  IF v_main.homograph_key <> '' OR v_main.pos NOT IN ('verb', 'noun', 'adjective', 'determiner') THEN
    RAISE EXCEPTION 'HOMOGRAPH_MAIN_INVALID';
  END IF;
  IF p_decision NOT IN ('r9_card', 'r8_same_forms', 'main_article', 'skipped') THEN
    RAISE EXCEPTION 'HOMOGRAPH_DECISION_INVALID';
  END IF;

  -- C-1113-22 (D17, agreed 13.11): R9 -> R8. The fresh paradigm of an existing R9 card's article equals the main
  -- card's: the R9 card is HIDDEN (binding inactive, dictionary_status excluded), never deleted; the link
  -- hidden -> visible (main) with the reason is kept in private.d10_lexeme_merge_links_v1. Guards ("skipped") never
  -- hide a card. Deterministic: the decision comes from the Ordbøkene paradigms, the same input gives the same result.
  SELECT b.lexeme_id INTO v_r9_owner
  FROM private.authoritative_morphology_article_bindings_v2 b
  JOIN public.lexemes l ON l.id = b.lexeme_id
  WHERE b.article_id = p_article_id AND b.is_active AND l.lemma = v_main.lemma AND l.pos = v_main.pos
    AND coalesce(l.homograph_key, '') <> ''
  LIMIT 1;
  IF p_decision = 'r8_same_forms' AND v_r9_owner IS NOT NULL THEN
    INSERT INTO private.d10_lexeme_merge_links_v1 (hidden_lexeme_id, visible_lexeme_id, reason, article_id,
      job_id, state, previous_dictionary_status, previous_exclusion_reason, evidence)
    SELECT v_r9_owner, p_main_lexeme_id, 'r8_same_forms_as_main', p_article_id, p_job_id, 'hidden',
      l.dictionary_status, l.dictionary_exclusion_reason, coalesce(p_evidence, '{}'::jsonb)
    FROM public.lexemes l WHERE l.id = v_r9_owner;
    UPDATE private.authoritative_morphology_article_bindings_v2 b SET is_active = false
    WHERE b.lexeme_id = v_r9_owner AND b.article_id = p_article_id;
    UPDATE public.lexemes l SET dictionary_status = 'excluded',
      dictionary_exclusion_reason = 'd10_r9_hidden_r8_same_forms_as_main', updated_at = now()
    WHERE l.id = v_r9_owner;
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
    IF EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 own
      WHERE own.lexeme_id=p_main_lexeme_id AND own.is_active AND own.dictionary_code='bm') THEN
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

  -- C-1113-22: R8 -> R9. The card of an R9 decision was hidden earlier by R8: binding active again, its own
  -- dictionary status back, the link marked restored (progress and data were kept on the card).
  IF p_decision = 'r9_card' AND v_card IS NOT NULL THEN
    UPDATE private.authoritative_morphology_article_bindings_v2 b SET is_active = true
    WHERE b.lexeme_id = v_card AND b.article_id = p_article_id AND NOT b.is_active;
    SELECT * INTO v_link FROM private.d10_lexeme_merge_links_v1 k
    WHERE k.hidden_lexeme_id = v_card AND k.state = 'hidden' ORDER BY k.created_at DESC LIMIT 1;
    IF FOUND THEN
      UPDATE public.lexemes l
      SET dictionary_status = coalesce(v_link.previous_dictionary_status, 'active'),
          dictionary_exclusion_reason = v_link.previous_exclusion_reason, updated_at = now()
      WHERE l.id = v_card;
      UPDATE private.d10_lexeme_merge_links_v1 k SET state = 'restored', restored_at = now(), restored_job_id = p_job_id
      WHERE k.id = v_link.id;
    END IF;
  END IF;

  -- C-1113-17 (D17): a new decision replaces the old one; a changed decision keeps the old one in evidence.previous
  INSERT INTO private.d10_homograph_article_decisions_v1 AS d (
    main_lexeme_id, article_id, decision, hgno, card_lexeme_id, job_id, evidence)
  VALUES (p_main_lexeme_id, p_article_id, p_decision, p_hgno,
    CASE WHEN p_decision IN ('r9_card', 'main_article') THEN v_card END, p_job_id,
    coalesce(p_evidence, '{}'::jsonb))
  ON CONFLICT (main_lexeme_id, dictionary_code, article_id) DO UPDATE
    SET decision = EXCLUDED.decision,
        hgno = EXCLUDED.hgno,
        card_lexeme_id = EXCLUDED.card_lexeme_id,
        job_id = EXCLUDED.job_id,
        evidence = EXCLUDED.evidence
          || CASE WHEN d.decision IS DISTINCT FROM EXCLUDED.decision
                    OR d.card_lexeme_id IS DISTINCT FROM EXCLUDED.card_lexeme_id
               THEN jsonb_build_object('previous', jsonb_build_object('decision', d.decision,
                      'card_lexeme_id', d.card_lexeme_id, 'hgno', d.hgno, 'decided_at', d.decided_at, 'job_id', d.job_id))
               ELSE '{}'::jsonb END,
        decided_at = now();

  RETURN CASE WHEN p_decision IN ('r9_card', 'main_article') THEN v_card END;
END
$function$
$new$,chr(13),'') THEN RETURN; END IF;
IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_record_homograph_decision_v1(p_main_lexeme_id uuid, p_article_id bigint, p_decision text, p_hgno integer, p_job_id uuid, p_evidence jsonb)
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
  v_r9_owner uuid;      -- C-1113-22: active R9 card that owns this article
  v_link record;
BEGIN
  SELECT * INTO v_main FROM public.lexemes WHERE id = p_main_lexeme_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'HOMOGRAPH_MAIN_NOT_FOUND'; END IF;
  IF v_main.homograph_key <> '' OR v_main.pos NOT IN ('verb', 'noun', 'adjective', 'determiner') THEN
    RAISE EXCEPTION 'HOMOGRAPH_MAIN_INVALID';
  END IF;
  IF p_decision NOT IN ('r9_card', 'r8_same_forms', 'main_article', 'skipped') THEN
    RAISE EXCEPTION 'HOMOGRAPH_DECISION_INVALID';
  END IF;

  -- C-1113-22 (D17, agreed 13.11): R9 -> R8. The fresh paradigm of an existing R9 card's article equals the main
  -- card's: the R9 card is HIDDEN (binding inactive, dictionary_status excluded), never deleted; the link
  -- hidden -> visible (main) with the reason is kept in private.d10_lexeme_merge_links_v1. Guards ("skipped") never
  -- hide a card. Deterministic: the decision comes from the Ordbøkene paradigms, the same input gives the same result.
  SELECT b.lexeme_id INTO v_r9_owner
  FROM private.authoritative_morphology_article_bindings_v2 b
  JOIN public.lexemes l ON l.id = b.lexeme_id
  WHERE b.article_id = p_article_id AND b.is_active AND l.lemma = v_main.lemma AND l.pos = v_main.pos
    AND coalesce(l.homograph_key, '') <> ''
  LIMIT 1;
  IF p_decision = 'r8_same_forms' AND v_r9_owner IS NOT NULL THEN
    INSERT INTO private.d10_lexeme_merge_links_v1 (hidden_lexeme_id, visible_lexeme_id, reason, article_id,
      job_id, state, previous_dictionary_status, previous_exclusion_reason, evidence)
    SELECT v_r9_owner, p_main_lexeme_id, 'r8_same_forms_as_main', p_article_id, p_job_id, 'hidden',
      l.dictionary_status, l.dictionary_exclusion_reason, coalesce(p_evidence, '{}'::jsonb)
    FROM public.lexemes l WHERE l.id = v_r9_owner;
    UPDATE private.authoritative_morphology_article_bindings_v2 b SET is_active = false
    WHERE b.lexeme_id = v_r9_owner AND b.article_id = p_article_id;
    UPDATE public.lexemes l SET dictionary_status = 'excluded',
      dictionary_exclusion_reason = 'd10_r9_hidden_r8_same_forms_as_main', updated_at = now()
    WHERE l.id = v_r9_owner;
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

  -- C-1113-22: R8 -> R9. The card of an R9 decision was hidden earlier by R8: binding active again, its own
  -- dictionary status back, the link marked restored (progress and data were kept on the card).
  IF p_decision = 'r9_card' AND v_card IS NOT NULL THEN
    UPDATE private.authoritative_morphology_article_bindings_v2 b SET is_active = true
    WHERE b.lexeme_id = v_card AND b.article_id = p_article_id AND NOT b.is_active;
    SELECT * INTO v_link FROM private.d10_lexeme_merge_links_v1 k
    WHERE k.hidden_lexeme_id = v_card AND k.state = 'hidden' ORDER BY k.created_at DESC LIMIT 1;
    IF FOUND THEN
      UPDATE public.lexemes l
      SET dictionary_status = coalesce(v_link.previous_dictionary_status, 'active'),
          dictionary_exclusion_reason = v_link.previous_exclusion_reason, updated_at = now()
      WHERE l.id = v_card;
      UPDATE private.d10_lexeme_merge_links_v1 k SET state = 'restored', restored_at = now(), restored_job_id = p_job_id
      WHERE k.id = v_link.id;
    END IF;
  END IF;

  -- C-1113-17 (D17): a new decision replaces the old one; a changed decision keeps the old one in evidence.previous
  INSERT INTO private.d10_homograph_article_decisions_v1 AS d (
    main_lexeme_id, article_id, decision, hgno, card_lexeme_id, job_id, evidence)
  VALUES (p_main_lexeme_id, p_article_id, p_decision, p_hgno,
    CASE WHEN p_decision IN ('r9_card', 'main_article') THEN v_card END, p_job_id,
    coalesce(p_evidence, '{}'::jsonb))
  ON CONFLICT (main_lexeme_id, dictionary_code, article_id) DO UPDATE
    SET decision = EXCLUDED.decision,
        hgno = EXCLUDED.hgno,
        card_lexeme_id = EXCLUDED.card_lexeme_id,
        job_id = EXCLUDED.job_id,
        evidence = EXCLUDED.evidence
          || CASE WHEN d.decision IS DISTINCT FROM EXCLUDED.decision
                    OR d.card_lexeme_id IS DISTINCT FROM EXCLUDED.card_lexeme_id
               THEN jsonb_build_object('previous', jsonb_build_object('decision', d.decision,
                      'card_lexeme_id', d.card_lexeme_id, 'hgno', d.hgno, 'decided_at', d.decided_at, 'job_id', d.job_id))
               ELSE '{}'::jsonb END,
        decided_at = now();

  RETURN CASE WHEN p_decision IN ('r9_card', 'main_article') THEN v_card END;
END
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112206_RECORDER_CHANGED'; END IF;
INSERT INTO private.d10_open16_backup_v1(key,payload) VALUES('function:ob-recorder-before',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_record_homograph_decision_v1(p_main_lexeme_id uuid, p_article_id bigint, p_decision text, p_hgno integer, p_job_id uuid, p_evidence jsonb)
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
  v_r9_owner uuid;      -- C-1113-22: active R9 card that owns this article
  v_link record;
BEGIN
  SELECT * INTO v_main FROM public.lexemes WHERE id = p_main_lexeme_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'HOMOGRAPH_MAIN_NOT_FOUND'; END IF;
  IF v_main.homograph_key <> '' OR v_main.pos NOT IN ('verb', 'noun', 'adjective', 'determiner') THEN
    RAISE EXCEPTION 'HOMOGRAPH_MAIN_INVALID';
  END IF;
  IF p_decision NOT IN ('r9_card', 'r8_same_forms', 'main_article', 'skipped') THEN
    RAISE EXCEPTION 'HOMOGRAPH_DECISION_INVALID';
  END IF;

  -- C-1113-22 (D17, agreed 13.11): R9 -> R8. The fresh paradigm of an existing R9 card's article equals the main
  -- card's: the R9 card is HIDDEN (binding inactive, dictionary_status excluded), never deleted; the link
  -- hidden -> visible (main) with the reason is kept in private.d10_lexeme_merge_links_v1. Guards ("skipped") never
  -- hide a card. Deterministic: the decision comes from the Ordbøkene paradigms, the same input gives the same result.
  SELECT b.lexeme_id INTO v_r9_owner
  FROM private.authoritative_morphology_article_bindings_v2 b
  JOIN public.lexemes l ON l.id = b.lexeme_id
  WHERE b.article_id = p_article_id AND b.is_active AND l.lemma = v_main.lemma AND l.pos = v_main.pos
    AND coalesce(l.homograph_key, '') <> ''
  LIMIT 1;
  IF p_decision = 'r8_same_forms' AND v_r9_owner IS NOT NULL THEN
    INSERT INTO private.d10_lexeme_merge_links_v1 (hidden_lexeme_id, visible_lexeme_id, reason, article_id,
      job_id, state, previous_dictionary_status, previous_exclusion_reason, evidence)
    SELECT v_r9_owner, p_main_lexeme_id, 'r8_same_forms_as_main', p_article_id, p_job_id, 'hidden',
      l.dictionary_status, l.dictionary_exclusion_reason, coalesce(p_evidence, '{}'::jsonb)
    FROM public.lexemes l WHERE l.id = v_r9_owner;
    UPDATE private.authoritative_morphology_article_bindings_v2 b SET is_active = false
    WHERE b.lexeme_id = v_r9_owner AND b.article_id = p_article_id;
    UPDATE public.lexemes l SET dictionary_status = 'excluded',
      dictionary_exclusion_reason = 'd10_r9_hidden_r8_same_forms_as_main', updated_at = now()
    WHERE l.id = v_r9_owner;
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
    IF EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 own
      WHERE own.lexeme_id=p_main_lexeme_id AND own.is_active AND own.dictionary_code='bm') THEN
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

  -- C-1113-22: R8 -> R9. The card of an R9 decision was hidden earlier by R8: binding active again, its own
  -- dictionary status back, the link marked restored (progress and data were kept on the card).
  IF p_decision = 'r9_card' AND v_card IS NOT NULL THEN
    UPDATE private.authoritative_morphology_article_bindings_v2 b SET is_active = true
    WHERE b.lexeme_id = v_card AND b.article_id = p_article_id AND NOT b.is_active;
    SELECT * INTO v_link FROM private.d10_lexeme_merge_links_v1 k
    WHERE k.hidden_lexeme_id = v_card AND k.state = 'hidden' ORDER BY k.created_at DESC LIMIT 1;
    IF FOUND THEN
      UPDATE public.lexemes l
      SET dictionary_status = coalesce(v_link.previous_dictionary_status, 'active'),
          dictionary_exclusion_reason = v_link.previous_exclusion_reason, updated_at = now()
      WHERE l.id = v_card;
      UPDATE private.d10_lexeme_merge_links_v1 k SET state = 'restored', restored_at = now(), restored_job_id = p_job_id
      WHERE k.id = v_link.id;
    END IF;
  END IF;

  -- C-1113-17 (D17): a new decision replaces the old one; a changed decision keeps the old one in evidence.previous
  INSERT INTO private.d10_homograph_article_decisions_v1 AS d (
    main_lexeme_id, article_id, decision, hgno, card_lexeme_id, job_id, evidence)
  VALUES (p_main_lexeme_id, p_article_id, p_decision, p_hgno,
    CASE WHEN p_decision IN ('r9_card', 'main_article') THEN v_card END, p_job_id,
    coalesce(p_evidence, '{}'::jsonb))
  ON CONFLICT (main_lexeme_id, dictionary_code, article_id) DO UPDATE
    SET decision = EXCLUDED.decision,
        hgno = EXCLUDED.hgno,
        card_lexeme_id = EXCLUDED.card_lexeme_id,
        job_id = EXCLUDED.job_id,
        evidence = EXCLUDED.evidence
          || CASE WHEN d.decision IS DISTINCT FROM EXCLUDED.decision
                    OR d.card_lexeme_id IS DISTINCT FROM EXCLUDED.card_lexeme_id
               THEN jsonb_build_object('previous', jsonb_build_object('decision', d.decision,
                      'card_lexeme_id', d.card_lexeme_id, 'hgno', d.hgno, 'decided_at', d.decided_at, 'job_id', d.job_id))
               ELSE '{}'::jsonb END,
        decided_at = now();

  RETURN CASE WHEN p_decision IN ('r9_card', 'main_article') THEN v_card END;
END
$function$
$new$; END $guard$;
