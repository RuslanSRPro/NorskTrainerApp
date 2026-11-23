-- C-1122-05. Source-scoped NAOB decision refresh; no existing cards are changed at install.
SET lock_timeout='5s';
SET statement_timeout='20s';
CREATE TABLE IF NOT EXISTS private.d10_naob_homograph_history_v2 (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 main_lexeme_id uuid,slug text,event text NOT NULL,previous jsonb NOT NULL,incoming jsonb,
 recorded_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.d10_naob_homograph_history_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_naob_homograph_history_v2 FROM PUBLIC,anon,authenticated;
INSERT INTO private.d10_naob_homograph_history_v2(main_lexeme_id,slug,event,previous)
SELECT c.main_lexeme_id,c.slug,'C-1122-05-install',to_jsonb(c)
FROM private.d10_naob_homograph_cards_v1 c
WHERE NOT EXISTS (SELECT 1 FROM private.d10_naob_homograph_history_v2 h
 WHERE h.main_lexeme_id=c.main_lexeme_id AND h.slug=c.slug AND h.event='C-1122-05-install');
DO $guard$
DECLARE current_def text;
BEGIN
 current_def:=replace(pg_get_functiondef('public.d10_record_naob_homograph_v1(uuid,text,text,integer,text,jsonb,uuid)'::regprocedure),chr(13),'');
 IF current_def=replace($new$CREATE OR REPLACE FUNCTION public.d10_record_naob_homograph_v1(p_main_lexeme_id uuid, p_slug text, p_decision text, p_hgno integer, p_definition text, p_evidence jsonb, p_job_id uuid)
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
  v_link record;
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
    -- C-1122-05: retain identity and history, not the old decision/evidence.
    v_card := v_row.card_lexeme_id;
    IF (v_row.decision = 'main_article' AND p_decision IN ('r9_card','r8_same_forms'))
       OR (p_decision = 'main_article' AND v_card IS NOT NULL AND v_card <> p_main_lexeme_id) THEN
      RAISE EXCEPTION 'NAOB_HOMOGRAPH_MAIN_REASSIGNMENT_REVIEW';
    END IF;
    INSERT INTO private.d10_naob_homograph_history_v2(main_lexeme_id,slug,event,previous,incoming)
    SELECT p_main_lexeme_id,p_slug,'refresh',
      jsonb_build_object('decision_row',to_jsonb(v_row),'card',to_jsonb(l)),
      jsonb_build_object('decision',p_decision,'hgno',p_hgno,'definition',p_definition,
        'evidence',p_evidence,'job_id',p_job_id)
    FROM (SELECT 1) s LEFT JOIN public.lexemes l ON l.id=v_card;
  END IF;

  IF p_decision = 'r8_same_forms' AND v_card IS NOT NULL AND v_card <> p_main_lexeme_id THEN
    -- A positive same-forms decision can hide a former R9; uncertainty never does.
    IF NOT EXISTS (SELECT 1 FROM private.d10_lexeme_merge_links_v1 k
      WHERE k.hidden_lexeme_id=v_card AND k.visible_lexeme_id=p_main_lexeme_id
        AND k.state='hidden' AND k.reason='naob_r8_same_forms_as_main'
        AND k.evidence->>'slug'=p_slug) THEN
      INSERT INTO private.d10_lexeme_merge_links_v1(hidden_lexeme_id,visible_lexeme_id,reason,
        job_id,state,previous_dictionary_status,previous_exclusion_reason,evidence)
      SELECT v_card,p_main_lexeme_id,'naob_r8_same_forms_as_main',p_job_id,'hidden',
        l.dictionary_status,l.dictionary_exclusion_reason,
        coalesce(p_evidence,'{}'::jsonb)||jsonb_build_object('provider','NAOB','slug',p_slug)
      FROM public.lexemes l WHERE l.id=v_card AND l.dictionary_status IS DISTINCT FROM 'excluded';
      UPDATE public.lexemes SET dictionary_status='excluded',
        dictionary_exclusion_reason='d10_naob_r9_hidden_r8_same_forms_as_main',updated_at=now()
      WHERE id=v_card AND dictionary_status IS DISTINCT FROM 'excluded';
    END IF;
  END IF;

  IF p_decision = 'main_article' THEN
    IF EXISTS (SELECT 1 FROM private.d10_naob_homograph_cards_v1 c
               WHERE c.main_lexeme_id = p_main_lexeme_id AND c.decision = 'main_article' AND c.slug <> p_slug) THEN
      RAISE EXCEPTION 'NAOB_HOMOGRAPH_MAIN_ALREADY_BOUND';
    END IF;
    v_card := p_main_lexeme_id;
  ELSIF p_decision = 'r9_card' THEN
    IF v_card IS NULL THEN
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
    -- Restore only exclusions created by this mechanism; keep all learning rows.
    SELECT * INTO v_link FROM private.d10_lexeme_merge_links_v1 k
    WHERE k.hidden_lexeme_id=v_card AND k.visible_lexeme_id=p_main_lexeme_id
      AND k.state='hidden' AND k.reason='naob_r8_same_forms_as_main'
      AND k.evidence->>'slug'=p_slug ORDER BY k.created_at DESC,k.id DESC LIMIT 1;
    IF FOUND THEN
      UPDATE public.lexemes SET dictionary_status=coalesce(v_link.previous_dictionary_status,'active'),
        dictionary_exclusion_reason=v_link.previous_exclusion_reason,updated_at=now()
      WHERE id=v_card AND dictionary_exclusion_reason='d10_naob_r9_hidden_r8_same_forms_as_main';
      IF FOUND THEN
        UPDATE private.d10_lexeme_merge_links_v1 SET state='restored',restored_at=now(),restored_job_id=p_job_id
        WHERE id=v_link.id;
      END IF;
    END IF;
  END IF;

  INSERT INTO private.d10_naob_homograph_cards_v1 (
    main_lexeme_id, slug, decision, hgno, card_lexeme_id, definition, evidence, job_id)
  VALUES (p_main_lexeme_id, p_slug, p_decision, p_hgno, v_card,
    nullif(left(btrim(coalesce(p_definition, '')), 1000), ''), coalesce(p_evidence, '{}'::jsonb), p_job_id)
  ON CONFLICT (main_lexeme_id,slug) DO UPDATE SET
    decision=excluded.decision,hgno=excluded.hgno,card_lexeme_id=excluded.card_lexeme_id,
    definition=excluded.definition,evidence=excluded.evidence,job_id=excluded.job_id,decided_at=now();

  RETURN CASE WHEN p_decision IN ('main_article','r9_card') THEN v_card END;
END
$function$
$new$,chr(13),'') THEN RETURN; END IF;
 IF current_def IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_record_naob_homograph_v1(p_main_lexeme_id uuid, p_slug text, p_decision text, p_hgno integer, p_definition text, p_evidence jsonb, p_job_id uuid)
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
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112205_LIVE_FUNCTION_CHANGED'; END IF;
 INSERT INTO private.d10_naob_homograph_history_v2(event,previous)
 VALUES ('C-1122-05-function',jsonb_build_object('definition',current_def));
 EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_record_naob_homograph_v1(p_main_lexeme_id uuid, p_slug text, p_decision text, p_hgno integer, p_definition text, p_evidence jsonb, p_job_id uuid)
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
  v_link record;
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
    -- C-1122-05: retain identity and history, not the old decision/evidence.
    v_card := v_row.card_lexeme_id;
    IF (v_row.decision = 'main_article' AND p_decision IN ('r9_card','r8_same_forms'))
       OR (p_decision = 'main_article' AND v_card IS NOT NULL AND v_card <> p_main_lexeme_id) THEN
      RAISE EXCEPTION 'NAOB_HOMOGRAPH_MAIN_REASSIGNMENT_REVIEW';
    END IF;
    INSERT INTO private.d10_naob_homograph_history_v2(main_lexeme_id,slug,event,previous,incoming)
    SELECT p_main_lexeme_id,p_slug,'refresh',
      jsonb_build_object('decision_row',to_jsonb(v_row),'card',to_jsonb(l)),
      jsonb_build_object('decision',p_decision,'hgno',p_hgno,'definition',p_definition,
        'evidence',p_evidence,'job_id',p_job_id)
    FROM (SELECT 1) s LEFT JOIN public.lexemes l ON l.id=v_card;
  END IF;

  IF p_decision = 'r8_same_forms' AND v_card IS NOT NULL AND v_card <> p_main_lexeme_id THEN
    -- A positive same-forms decision can hide a former R9; uncertainty never does.
    IF NOT EXISTS (SELECT 1 FROM private.d10_lexeme_merge_links_v1 k
      WHERE k.hidden_lexeme_id=v_card AND k.visible_lexeme_id=p_main_lexeme_id
        AND k.state='hidden' AND k.reason='naob_r8_same_forms_as_main'
        AND k.evidence->>'slug'=p_slug) THEN
      INSERT INTO private.d10_lexeme_merge_links_v1(hidden_lexeme_id,visible_lexeme_id,reason,
        job_id,state,previous_dictionary_status,previous_exclusion_reason,evidence)
      SELECT v_card,p_main_lexeme_id,'naob_r8_same_forms_as_main',p_job_id,'hidden',
        l.dictionary_status,l.dictionary_exclusion_reason,
        coalesce(p_evidence,'{}'::jsonb)||jsonb_build_object('provider','NAOB','slug',p_slug)
      FROM public.lexemes l WHERE l.id=v_card AND l.dictionary_status IS DISTINCT FROM 'excluded';
      UPDATE public.lexemes SET dictionary_status='excluded',
        dictionary_exclusion_reason='d10_naob_r9_hidden_r8_same_forms_as_main',updated_at=now()
      WHERE id=v_card AND dictionary_status IS DISTINCT FROM 'excluded';
    END IF;
  END IF;

  IF p_decision = 'main_article' THEN
    IF EXISTS (SELECT 1 FROM private.d10_naob_homograph_cards_v1 c
               WHERE c.main_lexeme_id = p_main_lexeme_id AND c.decision = 'main_article' AND c.slug <> p_slug) THEN
      RAISE EXCEPTION 'NAOB_HOMOGRAPH_MAIN_ALREADY_BOUND';
    END IF;
    v_card := p_main_lexeme_id;
  ELSIF p_decision = 'r9_card' THEN
    IF v_card IS NULL THEN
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
    -- Restore only exclusions created by this mechanism; keep all learning rows.
    SELECT * INTO v_link FROM private.d10_lexeme_merge_links_v1 k
    WHERE k.hidden_lexeme_id=v_card AND k.visible_lexeme_id=p_main_lexeme_id
      AND k.state='hidden' AND k.reason='naob_r8_same_forms_as_main'
      AND k.evidence->>'slug'=p_slug ORDER BY k.created_at DESC,k.id DESC LIMIT 1;
    IF FOUND THEN
      UPDATE public.lexemes SET dictionary_status=coalesce(v_link.previous_dictionary_status,'active'),
        dictionary_exclusion_reason=v_link.previous_exclusion_reason,updated_at=now()
      WHERE id=v_card AND dictionary_exclusion_reason='d10_naob_r9_hidden_r8_same_forms_as_main';
      IF FOUND THEN
        UPDATE private.d10_lexeme_merge_links_v1 SET state='restored',restored_at=now(),restored_job_id=p_job_id
        WHERE id=v_link.id;
      END IF;
    END IF;
  END IF;

  INSERT INTO private.d10_naob_homograph_cards_v1 (
    main_lexeme_id, slug, decision, hgno, card_lexeme_id, definition, evidence, job_id)
  VALUES (p_main_lexeme_id, p_slug, p_decision, p_hgno, v_card,
    nullif(left(btrim(coalesce(p_definition, '')), 1000), ''), coalesce(p_evidence, '{}'::jsonb), p_job_id)
  ON CONFLICT (main_lexeme_id,slug) DO UPDATE SET
    decision=excluded.decision,hgno=excluded.hgno,card_lexeme_id=excluded.card_lexeme_id,
    definition=excluded.definition,evidence=excluded.evidence,job_id=excluded.job_id,decided_at=now();

  RETURN CASE WHEN p_decision IN ('main_article','r9_card') THEN v_card END;
END
$function$
$new$;
END $guard$;
