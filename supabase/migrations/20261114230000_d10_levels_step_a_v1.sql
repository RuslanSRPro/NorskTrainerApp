-- 20261114230000_d10_levels_step_a_v1  (C-1114-17, step A of "promotion on one scale", decided 14.11.2026)
-- Honest lowering and two star corrections. No new cards are created by this step.
--  * Backup of the current levels and stars: private.d10_levels_backup_20261114 (to compare / restore).
--  * Stars: an expression with its own registered Ordbøkene sub-article = 5 (a unit inside another article and a
--    NAOB "uttrykk" = 4); a NAOB word article of an older check (part of speech never compared) = 3, not 5.
--  * Words: when an existing card is lowered after a COMPLETE check ("part of speech not confirmed", "not found
--    anywhere") the fresh evidence is written too - before only the status changed and the card kept its old stars.
--  * Expressions: an expression that did not pass the promotion gets its level and evidence from the fresh checks
--    after a COMPLETE check (before: the catalog was updated only on promotion, an expression was never lowered).
--    An incomplete check (a source failed) changes nothing; the item is reported as "check incomplete".
--  * Nothing is hidden from learning (decided 14.11) and nothing is deleted. A later analysis with evidence raises
--    the level again (the promotion overwrites).

CREATE TABLE IF NOT EXISTS private.d10_levels_backup_20261114 AS
SELECT s.entity_type, s.entity_id, s.stars, s.rating, s.computed_at,
       l.verification_status AS lexeme_status, l.verification_tier AS lexeme_tier,
       e.verification_status AS expression_status, now() AS backed_up_at
FROM public.verification_stars_v1 s
LEFT JOIN public.lexemes l ON s.entity_type = 'lexeme' AND l.id = s.entity_id
LEFT JOIN public.expression_catalog e ON s.entity_type = 'expression' AND e.id = s.entity_id;
REVOKE ALL ON private.d10_levels_backup_20261114 FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.d10_verification_rating_v1(p_evidence jsonb, p_pos text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare
  v_word boolean;
  v_card_pos text;
  v_src text;
  s jsonb;
  v_reg boolean; v_whole boolean; v_usage boolean;
  v_oq text; v_pm text; v_basis text; v_rp_pos text;
  v_kind text;
  k_ord text := 'none'; k_naob text := 'none'; k_lexin text := 'none'; k_wikt text := 'none'; k_sprak text := 'none';
  v_stars int;
begin
  v_card_pos := private.d10_base_pos_v1(p_pos);
  v_word := coalesce(lower(btrim(p_pos)), '') not in ('', 'expression', 'unknown')
            and lower(btrim(p_pos)) not like 'expression%';

  if p_evidence is null or jsonb_typeof(p_evidence) <> 'object' then
    return jsonb_build_object('version', 'd10_stars_v1', 'scale', 'v2', 'stars', 1, 'kind',
      case when v_word then 'word' else 'expression' end, 'basis', 'no_evidence');
  end if;

  foreach v_src in array array['Ordbokene', 'NAOB', 'Lexin', 'Wiktionary', 'Språkrådet'] loop
    s := p_evidence -> v_src;
    if s is null or jsonb_typeof(s) <> 'object' then continue; end if;
    if (s ->> 'found') is distinct from 'true' then continue; end if;
    v_reg   := (s ->> 'registered_entry') = 'true';
    v_whole := (s ->> 'whole_unit_match') = 'true';
    v_usage := (s ->> 'usage_match') = 'true';
    v_oq    := coalesce(s -> 'evidence' ->> 'original_quality', s ->> 'quality');
    v_pm    := s -> 'evidence' ->> 'pos_match';          -- null: older check
    v_basis := s -> 'evidence' ->> 'pos_basis';
    v_rp_pos := s -> 'evidence' -> 'raw_preview' ->> 'pos';
    v_kind := 'mention';                                  -- found, nothing stronger

    if v_src = 'Språkrådet' then
      k_sprak := 'mention';
      continue;

    elsif v_src = 'Ordbokene' then
      if v_reg and v_oq = 'registered_entry' then v_kind := 'article';
      elsif v_whole and v_oq = 'structured_entry_match' then
        -- C-1114-17: an expression with its OWN registered Ordbøkene sub-article (own article id, written by the
        -- promotion as "verified expression sub-article") is an article (5); a unit inside another article = record (4)
        v_kind := case when not v_word and coalesce(s ->> 'article_id', s -> 'evidence' ->> 'article_id', '') <> ''
                       then 'article' else 'record' end;
      end if;
      if v_kind in ('article', 'record') and v_word then
        if v_pm = 'mismatch'
           or (v_rp_pos is not null and private.d10_base_pos_v1(v_rp_pos) is distinct from v_card_pos) then
          v_kind := 'other_pos';
        elsif v_pm = 'match' or (v_rp_pos is not null and private.d10_base_pos_v1(v_rp_pos) = v_card_pos) then
          null;
        else
          v_kind := 'article_pos_unknown';
        end if;
      end if;
      k_ord := v_kind;

    elsif v_src = 'NAOB' then
      if not v_word then
        -- a registered "uttrykk" of the head word's article; an exact phrase on a page is only a mention
        if v_reg then v_kind := 'record'; end if;
      elsif v_pm = 'mismatch' then v_kind := 'other_pos';
      elsif v_pm = 'match' then
        -- the word's own article; a search listing is only a mention
        if v_reg or v_basis = 'naob_article_heading' then v_kind := 'article'; end if;
      elsif v_pm = 'unknown' then null;
      -- C-1114-17: an older check never compared the part of speech: an article, part of speech not confirmed (3)
      elsif v_reg then v_kind := 'article_pos_unknown';
      end if;
      k_naob := v_kind;

    elsif v_src = 'Lexin' then
      if not v_word then
        if v_reg or v_usage then v_kind := 'learner_entry'; end if;
      elsif v_pm = 'mismatch' then v_kind := 'other_pos';
      elsif v_pm = 'match' then v_kind := 'learner_entry';
      elsif v_pm = 'unknown' then null;
      elsif v_reg or v_usage then v_kind := 'learner_entry';
      end if;
      k_lexin := v_kind;

    elsif v_src = 'Wiktionary' then
      if not v_word then
        if v_oq in ('registered_entry', 'exact_expression_match') then v_kind := 'learner_entry'; end if;
      elsif v_pm = 'mismatch' then v_kind := 'other_pos';
      elsif v_pm = 'match' then
        if v_reg or v_oq = 'exact_expression_match' then v_kind := 'learner_entry'; end if;
      elsif v_pm = 'unknown' then null;
      elsif v_reg then v_kind := 'learner_entry';
      end if;
      k_wikt := v_kind;
    end if;
  end loop;

  v_stars := case
    when 'article' in (k_ord, k_naob) then 5
    when 'record' in (k_ord, k_naob) then 4
    when 'learner_entry' in (k_lexin, k_wikt) or 'article_pos_unknown' in (k_ord, k_naob) then 3
    when 'mention' in (k_ord, k_naob, k_lexin, k_wikt, k_sprak) then 2
    else 1 end;

  return jsonb_build_object(
    'version', 'd10_stars_v1', 'scale', 'v2',
    'stars', v_stars,
    'kind', case when v_word then 'word' else 'expression' end,
    'card_pos', v_card_pos,
    -- what each source really gave
    'sources', jsonb_build_object('ordbokene', k_ord, 'naob', k_naob, 'lexin', k_lexin,
      'wiktionary', k_wikt, 'sprakradet', k_sprak),
    -- the old fields and values, for the app build that does not read "sources" yet
    'ordbokene', case when k_ord in ('article', 'record') then 'article'
                      when k_ord in ('article_pos_unknown', 'other_pos') then k_ord else 'none' end,
    'naob', case when k_naob in ('article', 'record') then 'article'
                 when k_naob in ('mention', 'other_pos', 'article_pos_unknown') then k_naob else 'none' end,
    'lexin', case when k_lexin = 'learner_entry' then 'entry'
                  when k_lexin in ('mention', 'other_pos') then k_lexin else 'none' end,
    'wiktionary', case when k_wikt = 'learner_entry' then 'entry'
                       when k_wikt in ('mention', 'other_pos') then k_wikt else 'none' end,
    'sprakradet', k_sprak,
    'note', case when v_stars >= 3 and k_ord not in ('article', 'record') then 'no_ordbokene_article' end);
end;
$function$;


CREATE OR REPLACE FUNCTION public.d10_refresh_unpromoted_expressions_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-17: called at the end of d10_promote_gray_pos_clones_v1 (every orchestrator pass). An expression item that
-- the promotion left at the gate (not_promoted) and whose catalog row exists: after a COMPLETE check the catalog row
-- gets the level and the evidence of this analysis (rank 3 = usage_verified, below = candidate); the catalog trigger
-- copies them to the expression's card and the stars follow. Incomplete check: nothing changes, reported as "check
-- incomplete". Not touched when another item of this job promoted the same expression. Each item is handled once.
DECLARE
  v record;
  v_rank integer;
  v_ev jsonb;
  v_action text;
  v_lowered integer := 0;
  v_incomplete integer := 0;
BEGIN
  FOR v IN
    SELECT i.id, i.expression_id, i.result_summary
    FROM public.lexeme_processing_items i
    JOIN public.expression_catalog e ON e.id = i.expression_id
    WHERE i.job_id = p_job_id AND i.expression_id IS NOT NULL
      AND i.current_stage = 'admission_gate'
      AND i.result_summary->>'promotion_status' = 'not_promoted'
      AND NOT (i.result_summary ? 'card_action_version')
    FOR UPDATE OF i SKIP LOCKED
  LOOP
    CONTINUE WHEN EXISTS (SELECT 1 FROM public.lexeme_processing_items o
      WHERE o.job_id = p_job_id AND o.expression_id = v.expression_id AND o.id <> v.id
        AND o.result_summary->>'promotion_status' = 'expression_promoted');
    v_rank := CASE WHEN coalesce(v.result_summary->>'best_evidence_rank', '') ~ '^[0-9]+$'
                   THEN (v.result_summary->>'best_evidence_rank')::integer ELSE 0 END;
    IF private.d10_item_checks_complete_v1(v.id) THEN
      SELECT jsonb_object_agg(sc.source, jsonb_build_object(
               'status', sc.status, 'quality', sc.quality, 'found', sc.found,
               'registered_entry', sc.registered_entry, 'whole_unit_match', sc.whole_unit_match,
               'component_match', sc.component_match, 'usage_match', sc.usage_match,
               'authoritative_relations', coalesce(sc.authoritative_relations, '[]'::jsonb),
               'evidence', sc.evidence))
        INTO v_ev
      FROM public.lexeme_source_checks sc
      WHERE sc.item_id = v.id AND sc.status IN ('done', 'partial');
      UPDATE public.expression_catalog e SET
        verification_status = CASE WHEN v_rank >= 3 THEN 'usage_verified' ELSE 'candidate' END,
        verification_tier = CASE WHEN v_rank >= 3 THEN 'usage_evidence' WHEN v_rank = 2 THEN 'component_match'
                                 ELSE 'ai_candidate' END,
        verification_evidence = coalesce(v_ev, e.verification_evidence),
        last_verification_run = 'd10-expression-fresh-level-v1',
        updated_at = now()
      WHERE e.id = v.expression_id;
      v_action := CASE WHEN v_rank = 0 THEN 'not_found_anywhere' ELSE 'level_from_fresh_evidence' END;
      v_lowered := v_lowered + 1;
    ELSE
      v_action := 'check_incomplete';
      v_incomplete := v_incomplete + 1;
    END IF;
    UPDATE public.lexeme_processing_items i SET
      result_summary = coalesce(i.result_summary, '{}'::jsonb) || jsonb_build_object(
        'card_action', v_action, 'card_evidence_rank', v_rank,
        'card_not_found_anywhere', v_action = 'not_found_anywhere',
        'card_check_incomplete', v_action = 'check_incomplete',
        'card_action_version', 'd10_expression_fresh_level_v1'),
      updated_at = now()
    WHERE i.id = v.id;
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'level_from_fresh_evidence', v_lowered, 'check_incomplete', v_incomplete);
END
$function$;
REVOKE ALL ON FUNCTION public.d10_refresh_unpromoted_expressions_v1(uuid) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_refresh_unpromoted_expressions_v1(uuid) FROM anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_refresh_unpromoted_expressions_v1(uuid) TO service_role';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.d10_promote_gray_pos_clones_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  v_expressions jsonb;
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

-- one pass: every stored rating is recomputed with the new scale (only changed rows are written)
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT l.id, l.verification_evidence, l.pos FROM public.lexemes l LOOP
    PERFORM private.d10_stars_upsert_v1('lexeme', r.id, r.verification_evidence, r.pos);
  END LOOP;
  FOR r IN SELECT e.id, e.verification_evidence FROM public.expression_catalog e LOOP
    PERFORM private.d10_stars_upsert_v1('expression', r.id, r.verification_evidence, 'expression');
  END LOOP;
END $$;
