-- 20261113235000_d10_existing_card_fresh_guard_v1.sql
-- D10 13.11.2026, C-1113-21 (вопрос 3, D17; решение пользователя 13.11): каждая существующая карточка (и R9)
-- перепроверяется, уровень — по свежей проверке (5 -> 2 допустимо); слово, которому по свежим данным не быть карточкой,
-- — серая карточка с пометкой и в «Проблемні слова»; НО понижать только после ПОЛНОЙ проверки — сбой сети не должен
-- делать карточки серыми.
--   * private.d10_item_checks_complete_v1(item): все 5 источников ответили (done / partial, без quality error, без
--     lookup_fallback Ordbøkene);
--   * серый путь (C-1113-18): понижение только при полной проверке, иначе карточка как была + card_check_incomplete;
--   * новое: слово не найдено ни в одном источнике (not_found_anywhere), а карточка этой леммы и части речи есть ->
--     при полной проверке карточка серая + card_not_found_anywhere; при неполной — card_check_incomplete; пункт
--     остаётся у входа; карточку, продвинутую в этой задаче другим пунктом, не трогать; своя R9-карточка — по homograph_key;
--   * get_job_problem_items_v1: card_not_found (CARD_NOT_FOUND_IN_ANY_SOURCE), check_incomplete
--     (SOURCE_CHECK_INCOMPLETE_CARD_KEPT).
-- Функции заменены на месте (код и деплой функций не нужны). Карточки не удаляются.

CREATE OR REPLACE FUNCTION private.d10_item_checks_complete_v1(p_item_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1113-21: every source answered for this item: the 5 checks exist and each ended done / partial, without an
  -- error answer (quality 'error') and without the Ordbøkene search fallback (lookup_fallback = search unavailable)
  SELECT count(DISTINCT sc.source) >= 5
     AND bool_and(sc.status IN ('done', 'partial')
                  AND coalesce(sc.quality, '') <> 'error'
                  AND coalesce(sc.evidence->>'lookup_fallback', '') = '')
  FROM public.lexeme_source_checks sc
  WHERE sc.item_id = p_item_id
    AND sc.source IN ('Ordbokene', 'NAOB', 'Lexin', 'Språkrådet', 'Wiktionary');
$function$;
REVOKE ALL ON FUNCTION private.d10_item_checks_complete_v1(uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.d10_promote_gray_pos_clones_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  v_item record;
  v_evidence jsonb;
  v_lexeme_id uuid;
  v_created integer := 0;
  v_linked integer := 0;
  v_skipped integer := 0;
  v_decision jsonb;
  v_existing integer := 0;
  -- C-1113-18
  v_confirmed boolean;
  v_rank integer;
  v_card_promoted boolean;
  v_card_action text;
  v_complete boolean;
  v_nf record;
begin
  if p_job_id is null then raise exception 'INVALID_JOB_ID'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_job_id::text, 1016));

  for v_item in
    select i.id, i.normalized_lemma, i.surface_form, i.pos, i.result_summary,
      f.is_clone, f.is_ambiguous
    from public.lexeme_processing_items i
    cross join lateral (
      select
        coalesce(i.result_summary->>'clone_reason' = 'multi_pos_evidence_expansion_known_pos', false) as is_clone,
        exists (
          select 1 from public.lexeme_source_checks sc
          where sc.item_id = i.id and sc.source = 'Ordbokene' and sc.query_type = 'token'
            and sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
            and sc.evidence->'raw_preview'->>'pos' = i.pos
            and jsonb_typeof(sc.evidence->'raw_preview'->'candidate_article_ids') = 'array'
            and jsonb_array_length(sc.evidence->'raw_preview'->'candidate_article_ids') >= 2
        ) as is_ambiguous
    ) f
    where i.job_id = p_job_id
      and i.expression_id is null
      and i.lexeme_id is null
      and i.match_type = 'token'
      and i.current_stage = 'admission_gate'
      and (
        -- a part-of-speech clone (step B point 4)
        f.is_clone
        -- D10 16.10.2026: or Ordbøkene has SEVERAL Bokmål articles of this
        -- part of speech and none is bound to a card yet (passe adj.: I, II).
        -- The card is created here; the homograph step then gives it the
        -- article with the lowest number and creates the other cards (R8/R9).
        or f.is_ambiguous
        -- D10 17.10.2026 (agreed, variant A): or a card of this lemma and
        -- part of speech already exists (brenne, noun). The item is only
        -- linked to it: no new card, the card itself is not changed.
        or exists (
          select 1 from public.lexemes l
          where lower(l.lemma) = lower(i.normalized_lemma) and l.pos = i.pos
        )
      )
      and i.result_summary->>'promotion_status' = 'not_promoted'
      and i.result_summary->>'admission_status' in ('pos_unverified', 'weak_evidence_only')
      and nullif(btrim(i.normalized_lemma), '') is not null
    order by i.id
    for update of i skip locked
  loop
    v_decision := public.dictionary_admission_decision(
      v_item.normalized_lemma, v_item.surface_form, v_item.pos, 'token', null);
    if coalesce((v_decision->>'admit')::boolean, false) is not true then
      v_skipped := v_skipped + 1;
      continue;
    end if;

    -- D10 17.10.2026 (variant A) + 20.10.2026 (agreed, no downgrade): a card
    -- of this lemma and part of speech already exists -> the item is only
    -- linked to it (main card first). The card itself is NEVER changed, on
    -- every path (clone, several articles, existing card): grey stays on the
    -- job item; the card's level changes only by its own promotion rule.
    select l.id into v_lexeme_id
    from public.lexemes l
    where lower(l.lemma) = lower(v_item.normalized_lemma) and l.pos = v_item.pos
    order by (coalesce(l.homograph_key, '') = coalesce(v_item.result_summary->>'homograph_key', '')) desc,
             (coalesce(l.homograph_key, '') = '') desc, l.created_at nulls last, l.id
    limit 1;
    -- D10 10.11.2026 (agreed, d10_gray_clone_pos_evidence_v1): a NEW card for a part-of-speech
    -- clone only when a dictionary confirms the part of speech (Ordbokene / NAOB / Lexin pos_match).
    if v_lexeme_id is null and v_item.is_clone and not v_item.is_ambiguous and not exists (
      select 1 from public.lexeme_source_checks sc
      where sc.item_id = v_item.id and sc.status in ('done', 'partial') and sc.found is true
        and sc.source in ('Ordbokene', 'NAOB', 'Lexin')
        and sc.evidence->>'pos_match' = 'match'
        -- d10_gray_clone_pos_evidence_v2: only a registered entry of this part of speech
        and coalesce(sc.registered_entry::text, '') = 'true'
    ) then
      update public.lexeme_processing_items i
      set result_summary = coalesce(i.result_summary, '{}'::jsonb) || jsonb_build_object(
            'gray_skip_reason', 'POS_NOT_CONFIRMED_BY_DICTIONARY',
            'gray_skip_version', 'd10_gray_clone_pos_evidence_v1'),
          updated_at = now()
      where i.id = v_item.id;
      v_skipped := v_skipped + 1;
      continue;
    end if;
    if v_lexeme_id is null and not v_item.is_clone and not v_item.is_ambiguous then
      v_skipped := v_skipped + 1;   -- no card and no clone/articles: stays at the gate
      continue;
    end if;
    if v_lexeme_id is not null then
      -- D10 13.11.2026, C-1113-18 (D17, decision of the user): the existing card is no longer kept as it was. Its
      -- level follows the fresh evidence of this analysis (same scale as promotion: rank 3 = usage_verified, Lexin
      -- gives at most 3 stars); if no dictionary confirms this part of speech any more, the card turns grey
      -- (candidate / ai_candidate) and the job report says "part of speech not confirmed". The card is never
      -- deleted. Untouched if another item of this job promoted the same card (strong evidence wins).
      v_confirmed := exists (
        select 1 from public.lexeme_source_checks sc
        where sc.item_id = v_item.id and sc.status in ('done', 'partial') and sc.found is true
          and sc.source in ('Ordbokene', 'NAOB', 'Lexin')
          and sc.evidence->>'pos_match' = 'match'
          and coalesce(sc.registered_entry::text, '') = 'true');
      v_rank := case when coalesce(v_item.result_summary->>'best_evidence_rank', '') ~ '^[0-9]+$'
                     then (v_item.result_summary->>'best_evidence_rank')::integer end;
      v_card_promoted := exists (
        select 1 from public.lexeme_processing_items o
        where o.job_id = p_job_id and o.lexeme_id = v_lexeme_id and o.id <> v_item.id
          and o.result_summary->>'promotion_status' = 'promoted');
      v_card_action := null;
      -- C-1113-21: lower a card only after a COMPLETE check (all sources answered: no failed / retry / error /
      -- lookup fallback); otherwise the card keeps its level and the word is reported as "check incomplete"
      v_complete := private.d10_item_checks_complete_v1(v_item.id);
      if not v_card_promoted and not v_complete then
        v_card_action := 'check_incomplete';
      elsif not v_card_promoted then
        if not v_confirmed then
          update public.lexemes l
          set verification_status = 'candidate', verification_tier = 'ai_candidate',
              last_verification_run = 'd10-gray-existing-card-v3', updated_at = now()
          where l.id = v_lexeme_id;
          v_card_action := 'pos_not_confirmed';
        elsif v_item.result_summary->>'admission_status' = 'weak_evidence_only' and v_rank between 0 and 3 then
          select jsonb_object_agg(sc.source, jsonb_build_object(
                   'status', sc.status, 'quality', sc.quality, 'found', sc.found,
                   'registered_entry', sc.registered_entry, 'whole_unit_match', sc.whole_unit_match,
                   'component_match', sc.component_match, 'usage_match', sc.usage_match,
                   'authoritative_relations', coalesce(sc.authoritative_relations, '[]'::jsonb),
                   'evidence', sc.evidence))
            into v_evidence
          from public.lexeme_source_checks sc
          where sc.item_id = v_item.id and sc.status in ('done', 'partial');
          update public.lexemes l
          set verification_status = case when v_rank = 3 then 'usage_verified' else 'candidate' end,
              verification_tier = case v_rank when 3 then 'usage_evidence' when 2 then 'component_match'
                                  else 'ai_candidate' end,
              verification_evidence = coalesce(v_evidence, l.verification_evidence),
              last_verification_run = 'd10-gray-existing-card-v3', updated_at = now()
          where l.id = v_lexeme_id;
          v_card_action := 'level_from_fresh_evidence';
        end if;
      end if;
      update public.lexeme_processing_items i
      set lexeme_id = v_lexeme_id,
          status = 'done',
          current_stage = 'semantic_audit',
          result_summary = coalesce(i.result_summary, '{}'::jsonb) || jsonb_build_object(
            'promotion_status', 'promoted_gray',
            'lexeme_id', v_lexeme_id,
            'gray_reason', coalesce(i.result_summary->>'admission_reason', i.result_summary->>'admission_status'),
            'gray_path', case when v_item.is_clone then 'pos_clone'
                              when v_item.is_ambiguous then 'several_articles'
                              else 'existing_card' end,
            'promotion_version', 'd10_gray_existing_card_v3')
          || case when v_card_action is null then '{}'::jsonb
                  else jsonb_build_object('card_action', v_card_action, 'card_evidence_rank', v_rank,
                         'card_pos_not_confirmed', v_card_action = 'pos_not_confirmed',
                         'card_check_incomplete', v_card_action = 'check_incomplete') end,
          updated_at = now()
      where i.id = v_item.id;
      insert into public.lexeme_semantic_enrichment (lexeme_id, status, created_at, updated_at)
      values (v_lexeme_id, 'pending', now(), now())
      on conflict (lexeme_id) do update set status = 'pending', updated_at = now();
      v_existing := v_existing + 1;
      continue;
    end if;

    -- Same evidence shape as promote_verification_results_for_job.
    select jsonb_object_agg(sc.source, jsonb_build_object(
             'status', sc.status, 'quality', sc.quality, 'found', sc.found,
             'registered_entry', sc.registered_entry, 'whole_unit_match', sc.whole_unit_match,
             'component_match', sc.component_match, 'usage_match', sc.usage_match,
             'authoritative_relations', coalesce(sc.authoritative_relations, '[]'::jsonb),
             'evidence', sc.evidence))
      into v_evidence
    from public.lexeme_source_checks sc
    where sc.item_id = v_item.id and sc.status in ('done', 'partial');

    -- no card yet (checked above): a new grey card for a clone or for a
    -- word with several Ordbøkene articles of this part of speech.
    begin
      insert into public.lexemes (
        lemma, pos, display_form, source,
        verification_status, verification_tier, source_verified,
        verification_evidence, verification_version, last_verification_run,
        created_at, updated_at)
      values (
        v_item.normalized_lemma, v_item.pos,
        coalesce(nullif(v_item.surface_form, ''), v_item.normalized_lemma),
        'pipeline_gray_pos_clone',
        'candidate', 'ai_candidate', null,
        v_evidence, 5, 'd10-gray-pos-clone-v1', now(), now())
      on conflict do nothing
      returning id into v_lexeme_id;

      if v_lexeme_id is null then  -- created meanwhile by another job
        select l.id into v_lexeme_id
        from public.lexemes l
        where lower(l.lemma) = lower(v_item.normalized_lemma)
          and l.pos = v_item.pos and coalesce(l.homograph_key, '') = ''
        limit 1;
      else
        v_created := v_created + 1;
      end if;
    end;

    if v_lexeme_id is null then
      v_skipped := v_skipped + 1;
      continue;
    end if;

    update public.lexeme_processing_items i
    set lexeme_id = v_lexeme_id,
        status = 'done',
        current_stage = 'semantic_audit',
        result_summary = coalesce(i.result_summary, '{}'::jsonb) || jsonb_build_object(
          'promotion_status', 'promoted_gray',
          'lexeme_id', v_lexeme_id,
          'gray_reason', coalesce(i.result_summary->>'admission_reason', i.result_summary->>'admission_status'),
          'promotion_version', 'd10_gray_pos_clone_v2'),
        updated_at = now()
    where i.id = v_item.id;

    insert into public.lexeme_semantic_enrichment (lexeme_id, status, created_at, updated_at)
    values (v_lexeme_id, 'pending', now(), now())
    on conflict (lexeme_id) do update set status = 'pending', updated_at = now();
  end loop;

  -- C-1113-21 (D17, decision of the user 13.11): a word found in NO source while a card of this lemma and part of
  -- speech exists. After a complete check the card turns grey (candidate / ai_candidate) with the mark "not found in
  -- any source"; after an incomplete check (a source failed) the card keeps its level, the word is reported as "check
  -- incomplete". The item stays at the gate (nothing to enrich from); the card is never deleted. Untouched if
  -- another item of this job promoted the card. The card of the item's homograph number first (R9 cards).
  for v_nf in
    select i.id, i.result_summary,
      (select l.id from public.lexemes l
       where lower(l.lemma) = lower(i.normalized_lemma) and l.pos = i.pos
       order by (coalesce(l.homograph_key, '') = coalesce(i.result_summary->>'homograph_key', '')) desc,
                (coalesce(l.homograph_key, '') = '') desc, l.created_at nulls last, l.id
       limit 1) as card_id
    from public.lexeme_processing_items i
    where i.job_id = p_job_id and i.expression_id is null and i.lexeme_id is null
      and i.match_type = 'token' and i.current_stage = 'admission_gate'
      and i.result_summary->>'promotion_status' = 'not_promoted'
      and i.result_summary->>'admission_status' = 'not_found_anywhere'
      and coalesce(i.result_summary->>'card_action', '') = ''
      and nullif(btrim(i.normalized_lemma), '') is not null
    order by i.id
    for update of i skip locked
  loop
    continue when v_nf.card_id is null;
    continue when exists (
      select 1 from public.lexeme_processing_items o
      where o.job_id = p_job_id and o.lexeme_id = v_nf.card_id
        and o.result_summary->>'promotion_status' in ('promoted', 'promoted_gray'));
    if private.d10_item_checks_complete_v1(v_nf.id) then
      update public.lexemes l
      set verification_status = 'candidate', verification_tier = 'ai_candidate',
          last_verification_run = 'd10-not-found-existing-card-v1', updated_at = now()
      where l.id = v_nf.card_id;
      v_card_action := 'not_found_anywhere';
    else
      v_card_action := 'check_incomplete';
    end if;
    update public.lexeme_processing_items i
    set result_summary = coalesce(i.result_summary, '{}'::jsonb) || jsonb_build_object(
          'card_action', v_card_action, 'card_lexeme_id', v_nf.card_id,
          'card_not_found_anywhere', v_card_action = 'not_found_anywhere',
          'card_check_incomplete', v_card_action = 'check_incomplete',
          'card_action_version', 'd10_existing_card_fresh_v2'),
        updated_at = now()
    where i.id = v_nf.id;
  end loop;

  return jsonb_build_object('ok', true, 'created', v_created, 'linked', v_linked,
    'linked_existing', v_existing, 'skipped', v_skipped);
end;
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
