-- 20261117230000_d10_problem_main_sense_detail_v1.sql
-- C-1117-27 (agreed 17.11.2026): a card whose main sense could not be justified (AI_MAIN_SENSE_UNDETERMINED) or whose
-- answer named a sense outside its basis (AI_SENSE_REF_UNKNOWN / AI_SENSE_AMBIGUOUS) is listed in the problem list as
-- ai_main_sense_undetermined (was the general enrichment_error), with what stood behind it, from the card's refusal
-- (C-1117-25, private.d10_ai_review_rejections_v1, recorded in this job): the senses the AI named, the previous
-- choice (or why it was not used), the allowed senses of the card's basis and the default:
--   "... {named: 106786:4; previous: 106786:3 (not used: previous_answer_duplicate_senses); allowed: 106786:3,
--   106786:4; default: 106786:3}". A label block (C-1117-08) keeps its own reason. Everything else unchanged.
-- Guard: stops if the live body is not the one of 20261117130000 (whitespace ignored).
begin;

do $guard$
declare v_key text;
begin
  select md5(regexp_replace(p.prosrc, '\s+', '', 'g')) into v_key
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'get_job_problem_items_v1';
  if v_key is distinct from 'ea2f553eaba0428f7e11f153e1c8a38f' then
    raise exception 'BASE_CHANGED: get_job_problem_items_v1 key %, expected ea2f553eaba0428f7e11f153e1c8a38f', v_key;
  end if;
end
$guard$;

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
      -- C-1117-08: the main sense could not be chosen because of an unknown / unclassified Ordbokene label
      WHEN s.last_error LIKE '%label_block%' THEN 'ordbokene_label_unclassified'
      -- C-1117-27: no justified main sense / a sense outside the card's basis; the detail says what the AI named
      WHEN s.last_error ~ 'AI_MAIN_SENSE_UNDETERMINED|AI_SENSE_REF_UNKNOWN|AI_SENSE_AMBIGUOUS' THEN 'ai_main_sense_undetermined'
      -- C-1116-05: the review approved the translation, only the example part failed
      WHEN s.last_error LIKE '%AI_EXAMPLE_REVIEW_REJECTED%' AND s.last_error NOT LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_example_rejected'
      WHEN s.outcome_code = 'ai_review_rejected' THEN 'ai_rejected'
      WHEN s.last_error LIKE '%AI_EXAMPLE_HIGHLIGHTS_INVALID%' THEN 'ai_example_highlight'
      WHEN s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' THEN 'no_unique_article'
      WHEN s.last_error LIKE '%AI_POS_SENSE_REVIEW_REJECTED%' THEN 'ai_rejected'
      ELSE 'enrichment_error' END,
    s.chain || ': ' || coalesce(substring(s.last_error FROM '([A-Z][A-Z0-9_]{5,})'), s.outcome_code, s.status)
      -- C-1116-05: the reviewer's own words (C-1116-04 keeps them in the journal) instead of only the code
      || coalesce(' - ' || substring(s.last_error FROM 'review_reason\\?":\s*\\?"([^"\\]{1,250})'), '')
      -- C-1117-08: the label(s) that stood in the way of the main sense ("code@sense")
      || coalesce(' [' || substring(s.last_error FROM 'label_block\\?":\s*\\?"([^"\\]{1,250})') || ']', '')
      -- C-1117-27: what stood behind a main-sense refusal of the card (kept with its refusal, C-1117-25)
      || coalesce(' {' || diag.text || '}', ''),
    it.card
  FROM private.d10_job_enrichment_item_state_v1 s
  JOIN d10_jp_items it ON it.item_id = s.item_id
  LEFT JOIN LATERAL (
    SELECT concat_ws('; ',
        'named: ' || coalesce((SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(d.v -> 'proposed_sense_refs') x), '-'),
        'previous: ' || coalesce(d.v ->> 'previous_main_sense',
          (d.v -> 'previous_main_sense_skipped' ->> 'ref') || ' (not used: ' || (d.v -> 'previous_main_sense_skipped' ->> 'reason') || ')', '-'),
        'allowed: ' || coalesce((SELECT string_agg(a, ', ') FROM (SELECT a FROM jsonb_array_elements_text(d.v -> 'allowed_refs') a LIMIT 8) aa), '-'),
        'default: ' || coalesce(d.v ->> 'default_main_sense', '-')) AS text
    FROM (SELECT r.detail -> 'review' -> 'sense_diagnostic' AS v
          FROM private.d10_ai_review_rejections_v1 r
          WHERE it.card IS NOT NULL AND r.lexeme_id = it.card
            AND r.recorded_at >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)
            AND r.detail -> 'review' ? 'sense_diagnostic') d
    WHERE s.last_error ~ 'AI_MAIN_SENSE_UNDETERMINED|AI_SENSE_REF_UNKNOWN|AI_SENSE_AMBIGUOUS'
  ) diag ON true
  WHERE s.job_id = p_job_id
    AND (s.status = 'failed' OR (s.status = 'no_data' AND (s.outcome_code = 'ai_review_rejected'
         OR s.last_error LIKE '%SELECTED_BM_ARTICLE_REQUIRED%' OR s.last_error LIKE '%AI_%')))
    -- C-1113-23: an AI rejection that a later step of this job made good (a translation written after the job
    -- started, e.g. by the completion auditor) is not a problem any more ("brenne av")
    AND NOT (s.status = 'no_data' AND EXISTS (
      SELECT 1 FROM public.lexeme_processing_items pi
      JOIN public.entity_translations t
        ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
        OR (pi.expression_id IS NULL AND pi.lexeme_id IS NOT NULL AND t.lexeme_id = pi.lexeme_id)
      WHERE pi.id = s.item_id
        AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id)));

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

  -- C-1114-09: synonyms of stage 2 that were not processed in this job (parked for the next analysis) or that the
  -- resolver could not find
  INSERT INTO d10_jp_out
  SELECT c.target_text, CASE WHEN c.target_kind = 'expression' THEN 'expression' ELSE 'word' END,
    'synonym_unfinished', c.verification_evidence->>'stage2_unfinished_reason', NULL::uuid
  FROM public.synonym_candidate_queue c
  WHERE c.verification_evidence->>'stage2_unfinished' = p_job_id::text AND c.dispatch_status = 'awaiting_parent';
  INSERT INTO d10_jp_out
  SELECT c.target_text, CASE WHEN c.target_kind = 'expression' THEN 'expression' ELSE 'word' END,
    'synonym_not_found', c.verification_evidence->'stage_a'->>'reason', NULL::uuid
  FROM public.synonym_candidate_queue c
  WHERE c.source_job_id = p_job_id AND c.dispatch_status = 'not_dispatchable' AND c.stage1_status = 'needs_manual_review'
    AND c.verification_evidence ?| ARRAY['stage2_job', 'stage2_unfinished'];

  -- C-1117-03 (agreed 17.11.2026): the AI saw only part of the senses of a card (the list is limited for the request
  -- size) - not a silent cut: the card is listed with how many senses were shown of how many. Only translations
  -- written in this job (the review context keeps senses_truncated).
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, it.kind, 'senses_truncated',
    (t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' -> 'senses_truncated')::text,
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id = it.item_id
  JOIN public.entity_translations t
    ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
    OR (pi.expression_id IS NULL AND it.card IS NOT NULL AND t.lexeme_id = it.card)
  WHERE t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' ? 'senses_truncated'
    AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id);

  -- C-1117-07 (agreed 17.11.2026): an Ordbokene label unknown to the concept snapshot or not classified - the
  -- explanation is kept, the sense is not chosen automatically; listed so the snapshot can be completed. Only
  -- translations written in this job (the review context keeps ordbokene_labels_undecided).
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma, it.kind, 'ordbokene_label_unclassified',
    (t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' -> 'ordbokene_labels_undecided')::text,
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id = it.item_id
  JOIN public.entity_translations t
    ON (pi.expression_id IS NOT NULL AND t.expression_id = pi.expression_id)
    OR (pi.expression_id IS NULL AND it.card IS NOT NULL AND t.lexeme_id = it.card)
  WHERE t.enrichment_evidence -> 'review' -> 'approved_proposal' -> 'context' ? 'ordbokene_labels_undecided'
    AND greatest(t.created_at, t.updated_at) >= (SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id);

  RETURN QUERY SELECT DISTINCT o.lemma, o.kind, o.reason, o.detail, o.lexeme_id FROM d10_jp_out o
    ORDER BY o.reason, o.lemma;
END;
$function$;

commit;
