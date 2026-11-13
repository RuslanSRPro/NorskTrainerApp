-- 20261114100000_d10_homograph_r9_r8_transitions_v1.sql
-- D10 13.11.2026, C-1113-22 (вопрос 3, D17; согласовано 13.11): переходы R9 <-> R8 по свежим данным, без удаления.
--   * кандидаты шага омонимов: в Аудите и статьи существующих R9-карточек (раньше исключались — R9 не пересматривались);
--   * R8 по статье активной R9-карточки (парадигма совпала с главной): карточка СКРЫТА (привязка неактивна,
--     dictionary_status excluded, причина d10_r9_hidden_r8_same_forms_as_main), связь скрытая -> видимая (главная) с
--     причиной — private.d10_lexeme_merge_links_v1; данные и прогресс остаются на карточке;
--   * R9 по статье скрытой карточки (формы снова разошлись): привязка активна, прежний статус карточки вернулся, связь
--     restored; новая карточка — только если своей не было (не копим скрытые карточки на колебаниях);
--   * «пропущено» защитной проверкой по статье R9-карточки — карточка не скрывается, в отчёт «R9 на проверку»;
--   * «Проблемні слова»: r9_hidden, r9_restored, r9_review.
-- Решение принимает код по парадигмам Ordbøkene (статьи скачиваются заново, нечитаемая статья не решается) —
-- одинаковый вход даёт одинаковый результат, качелей нет. Код TypeScript и деплой функций не нужны.

CREATE TABLE IF NOT EXISTS private.d10_lexeme_merge_links_v1 (
  id bigserial PRIMARY KEY,
  hidden_lexeme_id uuid NOT NULL REFERENCES public.lexemes(id) ON DELETE CASCADE,
  visible_lexeme_id uuid NOT NULL REFERENCES public.lexemes(id) ON DELETE CASCADE,
  reason text NOT NULL,
  article_id bigint,
  job_id uuid,
  state text NOT NULL CHECK (state IN ('hidden', 'restored')),
  previous_dictionary_status text,
  previous_exclusion_reason text,
  evidence jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  restored_at timestamptz,
  restored_job_id uuid
);
REVOKE ALL ON private.d10_lexeme_merge_links_v1 FROM PUBLIC;
CREATE INDEX IF NOT EXISTS d10_lexeme_merge_links_v1_hidden_idx ON private.d10_lexeme_merge_links_v1 (hidden_lexeme_id, state);
CREATE INDEX IF NOT EXISTS d10_lexeme_merge_links_v1_visible_idx ON private.d10_lexeme_merge_links_v1 (visible_lexeme_id);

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
    -- C-1113-22: articles of existing R9 cards (homograph_key <> '') are decided again too (R9 -> R8 possible);
    -- only an article bound to another main card of this lemma and part of speech stays out
    AND NOT EXISTS (SELECT 1 FROM private.authoritative_morphology_article_bindings_v2 ob
                    JOIN public.lexemes ol ON ol.id = ob.lexeme_id
                    WHERE ob.article_id = a.article_id AND ob.is_active
                      AND ol.lemma = t.lemma AND ol.pos = t.pos AND coalesce(ol.homograph_key, '') = '')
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
$function$;

CREATE OR REPLACE FUNCTION public.get_job_problem_items_v1(p_job_id uuid)
 RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_owner uuid;
  v_ids uuid[];
  v_page uuid[];
  v_i integer;
BEGIN
  SELECT j.user_id INTO v_owner FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF NOT FOUND THEN RETURN; END IF;
  -- SQL Editor (session postgres), the service role, or the owner of the job
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role'
     AND v_owner IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'JOB_NOT_OWNED';
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS d10_jp_items(item_id uuid, lemma text, kind text, card uuid, stage text, summary jsonb) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS d10_jp_out(lemma text, kind text, reason text, detail text, lexeme_id uuid) ON COMMIT DROP;
  TRUNCATE d10_jp_items; TRUNCATE d10_jp_out;

  INSERT INTO d10_jp_items
  SELECT i.id, coalesce(e.lemma, l.lemma, i.normalized_lemma),
    CASE WHEN i.expression_id IS NOT NULL OR l.pos = 'expression' THEN 'expression' ELSE 'word' END,
    coalesce(i.lexeme_id, e.lexeme_id), i.current_stage, coalesce(i.result_summary, '{}'::jsonb)
  FROM public.lexeme_processing_items i
  LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
  LEFT JOIN public.lexemes l ON l.id = i.lexeme_id
  WHERE i.job_id = p_job_id;

  -- 1) stopped before the card became a learning card
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE
      WHEN it.summary->>'admission_status' = 'pos_unverified' OR it.summary->>'admission_reason' LIKE '%POS%' THEN 'pos_unconfirmed'
      WHEN it.summary->>'admission_status' = 'not_found_anywhere' THEN 'not_found'
      ELSE 'not_confirmed' END,
    it.summary->>'admission_reason', it.card
  FROM d10_jp_items it WHERE it.stage = 'admission_gate';

  -- 1b) C-1113-18: an existing card linked by the grey path whose part of speech no dictionary confirms any more
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind, 'pos_unconfirmed', 'POS_NOT_CONFIRMED_BY_FRESH_SOURCES', it.card
  FROM d10_jp_items it
  WHERE it.stage <> 'admission_gate' AND (it.summary->>'card_pos_not_confirmed') = 'true';

  -- 1c) C-1113-21: existing card not found in any source (turned grey) / card left as it was because a source failed
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE WHEN (it.summary->>'card_not_found_anywhere') = 'true' THEN 'card_not_found' ELSE 'check_incomplete' END,
    CASE WHEN (it.summary->>'card_not_found_anywhere') = 'true' THEN 'CARD_NOT_FOUND_IN_ANY_SOURCE'
         ELSE 'SOURCE_CHECK_INCOMPLETE_CARD_KEPT' END,
    coalesce(it.card, CASE WHEN coalesce(it.summary->>'card_lexeme_id', '') ~ '^[0-9a-f-]{36}$'
                           THEN (it.summary->>'card_lexeme_id')::uuid END)
  FROM d10_jp_items it
  WHERE (it.summary->>'card_not_found_anywhere') = 'true' OR (it.summary->>'card_check_incomplete') = 'true';

  -- 1d) C-1113-22: R9 -> R8 (card hidden) / R8 -> R9 (card restored) in this job; R9 card whose article a guard
  -- now skips (card kept, for review)
  INSERT INTO d10_jp_out
  SELECT l.lemma, 'word',
    CASE WHEN k.state = 'hidden' AND k.job_id = p_job_id THEN 'r9_hidden' ELSE 'r9_restored' END,
    CASE WHEN k.state = 'hidden' AND k.job_id = p_job_id THEN 'R9_HIDDEN_SAME_FORMS_AS_MAIN_ARTICLE_' || k.article_id
         ELSE 'R9_RESTORED_OWN_FORMS_ARTICLE_' || k.article_id END,
    k.hidden_lexeme_id
  FROM private.d10_lexeme_merge_links_v1 k
  JOIN public.lexemes l ON l.id = k.hidden_lexeme_id
  WHERE (k.state = 'hidden' AND k.job_id = p_job_id) OR (k.state = 'restored' AND k.restored_job_id = p_job_id);
  INSERT INTO d10_jp_out
  SELECT ol.lemma, 'word', 'r9_review', 'R9_ARTICLE_SKIPPED_BY_GUARD_' || coalesce(d.evidence->>'reason', '') || '_' || d.article_id,
    ol.id
  FROM private.d10_homograph_article_decisions_v1 d
  JOIN private.authoritative_morphology_article_bindings_v2 ob ON ob.article_id = d.article_id AND ob.is_active
  JOIN public.lexemes ol ON ol.id = ob.lexeme_id AND coalesce(ol.homograph_key, '') <> ''
  JOIN public.lexemes m ON m.id = d.main_lexeme_id AND m.lemma = ol.lemma AND m.pos = ol.pos
  WHERE d.job_id = p_job_id AND d.decision = 'skipped';

  -- 2) enrichment steps that ended without a result
  INSERT INTO d10_jp_out
  SELECT it.lemma, it.kind,
    CASE
      WHEN s.outcome_code = 'ai_review_rejected' THEN 'ai_rejected'
      WHEN s.last_error LIKE '%AI_EXAMPLE_HIGHLIGHTS_INVALID%' THEN 'ai_example_highlight'
      WHEN s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' THEN 'no_unique_article'
      WHEN s.last_error LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_rejected'
      ELSE 'enrichment_error' END,
    s.chain || ': ' || coalesce(substring(s.last_error FROM '([A-Z][A-Z0-9_]{5,})'), s.outcome_code, s.status),
    it.card
  FROM private.d10_job_enrichment_item_state_v1 s
  JOIN d10_jp_items it ON it.item_id = s.item_id
  WHERE s.job_id = p_job_id
    AND (s.status = 'failed' OR (s.status = 'no_data' AND (s.outcome_code = 'ai_review_rejected'
         OR s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' OR s.last_error LIKE '%AI_%')));

  -- 3) the learning cards of the job as the app shows them now
  SELECT array_agg(DISTINCT it.card) INTO v_ids FROM d10_jp_items it
  JOIN public.lexemes l ON l.id = it.card
  WHERE it.stage <> 'admission_gate' AND l.is_learning_lexeme AND coalesce(l.dictionary_status, 'active') = 'active';
  IF v_ids IS NOT NULL THEN
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_tr(lexeme_id uuid, language_code text) ON COMMIT DROP;
    CREATE TEMP TABLE IF NOT EXISTS d10_jp_ex(lexeme_id uuid, n bigint, example_text text, translation_uk text) ON COMMIT DROP;
    TRUNCATE d10_jp_tr; TRUNCATE d10_jp_ex;
    FOR v_i IN 0 .. (cardinality(v_ids) - 1) / 50 LOOP
      v_page := v_ids[v_i * 50 + 1 : v_i * 50 + 50];
      INSERT INTO d10_jp_tr SELECT t.lexeme_id, t.language_code
        FROM public.get_canonical_lexeme_translations_v1(v_page) t WHERE nullif(btrim(t.translation), '') IS NOT NULL;
      INSERT INTO d10_jp_ex SELECT x.lexeme_id, x.n, x.example_text, x.translation_uk
        FROM public.get_canonical_lexeme_examples_v1(v_page)
          WITH ORDINALITY AS x(lexeme_id, expression_id, id, example_text, translation_uk, source, cefr_level, enrichment_evidence, n);
    END LOOP;
    INSERT INTO d10_jp_out
    SELECT DISTINCT ON (c.id, r.reason) coalesce(it.lemma, l.lemma), CASE WHEN l.pos = 'expression' THEN 'expression' ELSE 'word' END,
      r.reason, NULL, c.id
    FROM unnest(v_ids) AS c(id)
    JOIN public.lexemes l ON l.id = c.id
    LEFT JOIN d10_jp_items it ON it.card = c.id
    CROSS JOIN LATERAL (
      SELECT 'no_translation' AS reason WHERE NOT EXISTS (SELECT 1 FROM d10_jp_tr t WHERE t.lexeme_id = c.id AND t.language_code = 'uk')
      UNION ALL SELECT 'no_translation_en' WHERE NOT EXISTS (SELECT 1 FROM d10_jp_tr t WHERE t.lexeme_id = c.id AND t.language_code = 'en')
      UNION ALL SELECT 'no_example' WHERE NOT EXISTS (SELECT 1 FROM d10_jp_ex x WHERE x.lexeme_id = c.id AND nullif(btrim(x.example_text), '') IS NOT NULL)
      UNION ALL SELECT 'example_no_translation' WHERE EXISTS (
        SELECT 1 FROM (SELECT DISTINCT ON (x.lexeme_id) x.* FROM d10_jp_ex x WHERE x.lexeme_id = c.id ORDER BY x.lexeme_id, x.n) f
        WHERE nullif(btrim(f.example_text), '') IS NOT NULL AND nullif(btrim(f.translation_uk), '') IS NULL)
    ) r;
  END IF;

  RETURN QUERY SELECT DISTINCT o.lemma, o.kind, o.reason, o.detail, o.lexeme_id FROM d10_jp_out o
    ORDER BY o.reason, o.lemma;
END;
$function$;
