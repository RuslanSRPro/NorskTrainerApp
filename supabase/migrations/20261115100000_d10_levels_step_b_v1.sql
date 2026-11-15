-- 20261115100000_d10_levels_step_b_v1  (C-1114-18, step B of "promotion on one scale", decided 14.11.2026)
-- New word cards at levels 3 and 2 (after 20261114230000). d10_promote_gray_pos_clones_v1, one new path:
-- a word with weak evidence, without a card, not a part-of-speech clone, not several Ordbøkene articles ->
--   level 3 (learner dictionary entry of this part of speech: Lexin / Wiktionary) -> a card, usage_verified, 3 stars;
--   level 2 (only a mention) -> a grey card with the part of speech of the text analyzer, marked not confirmed;
--   level 1 or no usable part of speech (noun / verb / adjective / adverb) -> stays at the gate (reported as before).
-- The level comes from d10_verification_rating_v1 (the same function as the stars). The admission rules
-- (dictionary_admission_decision: function words etc.) still apply. The new card goes through all the chains like
-- the grey cards before. Words with a part-of-speech CONFLICT are not touched. Expressions: see CHANGELOG.

CREATE OR REPLACE FUNCTION public.d10_promote_gray_pos_clones_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  v_expressions jsonb;
  v_level integer;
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
        -- C-1114-18 (step B, decided 14.11): or a word with weak evidence - its level decides below
        -- (3 = learner dictionary entry -> card, 2 = only a mention -> grey card, 1 -> stays at the gate)
        or i.result_summary->>'admission_status' = 'weak_evidence_only'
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
    v_level := null;
    if v_lexeme_id is null and not v_item.is_clone and not v_item.is_ambiguous then
      -- C-1114-18 (step B): no card, not a clone, not several articles. The level of the fresh evidence (the same
      -- function as the stars) decides: 3 -> a card (learner dictionary entry of this part of speech), 2 -> a grey
      -- card with the part of speech of the text analyzer (marked "not confirmed"), 1 -> stays at the gate.
      -- Safeguard (decided 14.11): no part of speech at all -> no card (nothing to stand on).
      if v_item.result_summary->>'admission_status' = 'weak_evidence_only' then
        select (public.d10_verification_rating_v1(jsonb_object_agg(sc.source, jsonb_build_object(
                  'status', sc.status, 'quality', sc.quality, 'found', sc.found,
                  'registered_entry', sc.registered_entry, 'whole_unit_match', sc.whole_unit_match,
                  'component_match', sc.component_match, 'usage_match', sc.usage_match,
                  'evidence', sc.evidence)), v_item.pos)->>'stars')::integer
          into v_level
        from public.lexeme_source_checks sc
        where sc.item_id = v_item.id and sc.status in ('done', 'partial');
      end if;
      if coalesce(v_level, 1) < 2
         or private.d10_base_pos_v1(v_item.pos) is null
         or private.d10_base_pos_v1(v_item.pos) not in ('noun', 'verb', 'adjective', 'adverb') then
        if coalesce(v_level, 1) >= 2 then
          update public.lexeme_processing_items i
          set result_summary = coalesce(i.result_summary, '{}'::jsonb) || jsonb_build_object(
                'gray_skip_reason', 'NO_PART_OF_SPEECH_FOR_CARD', 'gray_level', v_level,
                'gray_skip_version', 'd10_level_cards_v1'),
              updated_at = now()
          where i.id = v_item.id and i.result_summary->>'gray_skip_reason' is distinct from 'NO_PART_OF_SPEECH_FOR_CARD';
        end if;
        v_skipped := v_skipped + 1;   -- stays at the gate
        continue;
      end if;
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
              -- C-1114-17: the fresh evidence is written too, so the stars follow the lowered level
              verification_evidence = coalesce((select jsonb_object_agg(sc.source, jsonb_build_object(
                   'status', sc.status, 'quality', sc.quality, 'found', sc.found,
                   'registered_entry', sc.registered_entry, 'whole_unit_match', sc.whole_unit_match,
                   'component_match', sc.component_match, 'usage_match', sc.usage_match,
                   'authoritative_relations', coalesce(sc.authoritative_relations, '[]'::jsonb),
                   'evidence', sc.evidence))
                 from public.lexeme_source_checks sc
                 where sc.item_id = v_item.id and sc.status in ('done', 'partial')), l.verification_evidence),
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
        -- C-1114-18: level 3 = a card of the learner-dictionary level; level 2 and the older paths = grey
        case when v_level = 3 then 'usage_verified' else 'candidate' end,
        case when v_level = 3 then 'usage_evidence' else 'ai_candidate' end, null,
        v_evidence, 5,
        case v_level when 3 then 'd10-level-3-card-v1' when 2 then 'd10-level-2-gray-card-v1'
                     else 'd10-gray-pos-clone-v1' end, now(), now())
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
          'promotion_version', 'd10_gray_pos_clone_v2')
          -- C-1114-18: a card made by its level (3 / 2); level 2 = part of speech from the text analyzer
          || case when v_level is not null then jsonb_build_object('gray_level', v_level,
               'gray_path', case when v_level = 3 then 'level_3_learner_dictionary' else 'level_2_mention' end,
               'pos_from_analyzer_unconfirmed', v_level = 2) else '{}'::jsonb end,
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
          -- C-1114-17: the fresh evidence is written too, so the stars follow the lowered level
          verification_evidence = coalesce((select jsonb_object_agg(sc.source, jsonb_build_object(
                   'status', sc.status, 'quality', sc.quality, 'found', sc.found,
                   'registered_entry', sc.registered_entry, 'whole_unit_match', sc.whole_unit_match,
                   'component_match', sc.component_match, 'usage_match', sc.usage_match,
                   'authoritative_relations', coalesce(sc.authoritative_relations, '[]'::jsonb),
                   'evidence', sc.evidence))
                 from public.lexeme_source_checks sc
                 where sc.item_id = v_nf.id and sc.status in ('done', 'partial')), l.verification_evidence),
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

  -- C-1114-17: expressions that did not pass the promotion follow the fresh evidence too (never breaks this step)
  begin
    v_expressions := public.d10_refresh_unpromoted_expressions_v1(p_job_id);
  exception when others then
    v_expressions := jsonb_build_object('ok', false, 'error', sqlstate || ':' || sqlerrm);
  end;

  return jsonb_build_object('ok', true, 'created', v_created, 'linked', v_linked,
    'linked_existing', v_existing, 'skipped', v_skipped, 'expressions', v_expressions);
end;
$function$;
