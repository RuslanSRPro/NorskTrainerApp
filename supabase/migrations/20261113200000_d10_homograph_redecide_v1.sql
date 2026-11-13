-- 20261113200000_d10_homograph_redecide_v1.sql
-- D10 13.11.2026, C-1113-17 (вопрос 3, правило D17 «в Аудите ограничений нет»; M013, лексические омонимы R8 / R9).
-- Было: статья, по которой решение записано хоть когда-то, больше не попадала в кандидаты шага омонимов
-- (d10_homograph_candidates_for_job_v1: NOT EXISTS decisions), а запись решения шла ON CONFLICT DO NOTHING —
-- решения «пропущено» / «R8» не пересматривались, даже если Ordbøkene изменил статьи.
-- Теперь (обе функции заменены на месте, имя / аргументы / ответ прежние — код и деплой функций не нужны):
--   * кандидаты: решение учитывается, только если принято в ЭТОМ анализе (decided_at >= начала задачи);
--   * запись: новое решение заменяет старое; изменившееся — старое в evidence.previous (решение, карточка, время, задача).
-- Не входит: карточки не удаляются и не сливаются; статьи, уже привязанные к карточке (главной или II), из кандидатов
-- исключаются, как раньше (проверка существующих R9-карточек — отдельно). Омонимы по частям речи (этапы 02 / 04) — отдельно.

CREATE OR REPLACE FUNCTION public.d10_homograph_candidates_for_job_v1(p_job_id uuid, p_limit integer DEFAULT 20)
 RETURNS TABLE(item_id uuid, main_lexeme_id uuid, lemma text, pos text, main_article_ids bigint[], article_id bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH tok AS (
    SELECT DISTINCT ON (i.lexeme_id) i.id AS item_id, l.id AS lexeme_id, l.lemma, l.pos
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE i.job_id = p_job_id AND i.match_type = 'token'
      AND i.current_stage = 'semantic_audit'
      -- promoted in this job OR already verified (skipped checks): every
      -- analysed word gets the full picture (R9-auto, 14.10.2026)
      AND (i.result_summary->>'promotion_status' = 'promoted' OR i.status = 'done')
      AND l.homograph_key = ''
      AND l.pos IN ('verb', 'noun', 'adjective', 'determiner')
    ORDER BY i.lexeme_id, i.id
  ),
  arts AS (
    -- rejected homographs of the main card's binding
    SELECT t.item_id, t.lexeme_id, x::bigint AS article_id
    FROM tok t
    JOIN private.authoritative_morphology_article_bindings_v2 b
      ON b.lexeme_id = t.lexeme_id AND b.is_active AND b.pos = t.pos
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(b.evidence->'rejectedHomographArticleIds') = 'array'
           THEN b.evidence->'rejectedHomographArticleIds' ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
    UNION
    -- article candidates of the Ordbøkene token check of this item
    SELECT t.item_id, t.lexeme_id, x::bigint
    FROM tok t
    JOIN public.lexeme_source_checks sc
      ON sc.item_id = t.item_id AND sc.source = 'Ordbokene' AND sc.query_type = 'token'
     AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'candidate_article_ids') = 'array'
           THEN sc.evidence->'raw_preview'->'candidate_article_ids' ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
  )
  SELECT a.item_id, a.lexeme_id, t.lemma, t.pos,
         public.d10_lexeme_article_ids_v1(a.lexeme_id), a.article_id
  FROM arts a JOIN tok t ON t.item_id = a.item_id
  WHERE NOT (a.article_id = ANY (public.d10_lexeme_article_ids_v1(a.lexeme_id)))
    -- C-1113-17 (D17): a decision counts only if it was made within THIS analysis (after the job started);
    -- older decisions (skipped / r8_same_forms) are decided again from the fresh article
    AND NOT EXISTS (SELECT 1 FROM private.d10_homograph_article_decisions_v1 d
                    WHERE d.main_lexeme_id = a.lexeme_id AND d.article_id = a.article_id
                      AND d.decided_at >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id))
    AND NOT EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 ob
                    JOIN public.lexemes ol ON ol.id = ob.lexeme_id
                    WHERE ob.article_id = a.article_id AND ob.is_active
                      AND ol.lemma = t.lemma AND ol.pos = t.pos)
  ORDER BY a.lexeme_id, a.article_id
  LIMIT greatest(1, least(coalesce(p_limit, 20), 100));
$function$;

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
$function$;
