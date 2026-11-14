-- 20261114160000_d10_job_stage2_no_child_jobs_v1  (C-1114-09, decided 14.11.2026; after 20261114150000)
-- A text analysis creates NO synonym child jobs (decided 14.11: family 360 and synonyms in one job, no "insurance"):
--  * a synonym that could not be processed in stage 2 (resolver stalled, head word not confirmed) is PARKED:
--    verification_evidence.stage2_unfinished = job (+ reason), it stays awaiting_parent, the dispatcher and the
--    resolver's child jobs never take it; it is listed in the job report (get_job_problem_items_v1:
--    synonym_unfinished) and the next analysis of its source collects it again (stage 2 unparks it);
--  * a synonym the resolver could not find (failed) is listed as synonym_not_found.
-- The background walk of the whole base is unchanged (decided 14.11: discussed separately).

CREATE OR REPLACE FUNCTION public.d10_resolution_owned_v1(p_norm text, p_kind text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1114-07: a resolver answer for this text belongs to stage 2 of a job (d10_job_stage2_pull_v1 takes it)
  SELECT EXISTS (SELECT 1 FROM public.synonym_candidate_queue c
                 WHERE c.dispatch_status = 'awaiting_parent' AND c.origin_depth = 0 AND c.target_kind = p_kind
                   AND lower(btrim(c.target_text)) = p_norm AND c.verification_evidence ?| ARRAY['stage2_job', 'stage2_unfinished']);  -- C-1114-09: parked too
$function$;

CREATE OR REPLACE FUNCTION public.d10_expr_resolver_record_v1(p_norm text, p_lease_token uuid, p_outcome text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  r public.synonym_expression_resolution_v1%rowtype;
  v_outcome text := p_outcome;
  v_reason text;
  v_dispatch jsonb;
  v_n integer := 0;
  v_kind text;
BEGIN
  SELECT * INTO r FROM public.synonym_expression_resolution_v1
  WHERE norm_text = p_norm AND status = 'processing' AND lease_token = p_lease_token FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', true, 'applied', false, 'stale', true); END IF;
  p_data := coalesce(p_data, '{}'::jsonb);
  -- D10 29.10.2026: words (kind 'word') are resolved here too; their candidates are lexeme targets
  v_kind := CASE WHEN r.kind = 'word' THEN 'lexeme' ELSE 'expression' END;

  IF v_outcome = 'retry' AND r.attempts >= 3 THEN
    v_outcome := 'failed';
    p_data := p_data || jsonb_build_object('reason', 'network');
  END IF;

  IF v_outcome = 'resolved' THEN
    UPDATE public.synonym_expression_resolution_v1 SET status = 'resolved',
      expression_id = (p_data->>'expression_id')::uuid, evidence = evidence || p_data,
      lease_token = NULL, lease_until = NULL, last_error = NULL, updated_at = now()
    WHERE norm_text = p_norm;
    UPDATE public.synonym_candidate_queue SET dispatch_status = 'pending', stage1_status = 'candidate',
      verification_evidence = (verification_evidence - 'stage_a') || jsonb_build_object('expression_resolver',
        jsonb_build_object('status', 'resolved', 'at', now(), 'expression_id', p_data->>'expression_id')),
      updated_at = now()
    WHERE dispatch_status = 'awaiting_parent' AND origin_depth = 0 AND target_kind = v_kind
      AND lower(btrim(target_text)) = p_norm
      -- C-1114-07: a candidate owned by stage 2 of a job waits for d10_job_stage2_pull_v1 (same job, no child job)
      AND NOT (verification_evidence ?| ARRAY['stage2_job', 'stage2_unfinished']);  -- C-1114-09: parked too
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_dispatch := public.d10_synonym_dispatch_v1(NULL);
  ELSIF v_outcome = 'explanation' THEN
    UPDATE public.synonym_expression_resolution_v1 SET status = 'explanation', evidence = evidence || p_data,
      lease_token = NULL, lease_until = NULL, last_error = NULL, updated_at = now()
    WHERE norm_text = p_norm;
    UPDATE public.synonym_candidate_queue SET dispatch_status = 'not_dispatchable', stage1_status = 'rejected',
      verification_evidence = verification_evidence || jsonb_build_object('stage_a',
        jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver')),
      updated_at = now()
    WHERE dispatch_status = 'awaiting_parent' AND origin_depth = 0 AND target_kind = v_kind
      AND lower(btrim(target_text)) = p_norm;
    GET DIAGNOSTICS v_n = ROW_COUNT;
  ELSIF v_outcome = 'parent_needed' THEN
    UPDATE public.synonym_expression_resolution_v1 SET status = 'parent_needed',
      parent_lemma = lower(btrim(p_data->>'parent_lemma')), parent_article_id = (p_data->>'parent_article_id')::bigint,
      parent_pos = nullif(btrim(p_data->>'parent_pos'), ''),
      own_article_id = (p_data->>'own_article_id')::bigint, rounds = rounds + 1, evidence = evidence || p_data,
      lease_token = NULL, lease_until = NULL, last_error = NULL, updated_at = now()
    WHERE norm_text = p_norm;
  ELSIF v_outcome = 'word_pos' THEN
    UPDATE public.synonym_expression_resolution_v1 SET status = 'word_ready',
      word_pos = ARRAY(SELECT DISTINCT jsonb_array_elements_text(coalesce(p_data->'pos', '[]'::jsonb)) ORDER BY 1),
      evidence = evidence || p_data, lease_token = NULL, lease_until = NULL, last_error = NULL, updated_at = now()
    WHERE norm_text = p_norm;
  ELSIF v_outcome = 'retry' THEN
    UPDATE public.synonym_expression_resolution_v1 SET status = 'retry_wait',
      next_attempt_at = now() + make_interval(mins => 10 * attempts), last_error = left(p_data->>'error', 500),
      lease_token = NULL, lease_until = NULL, updated_at = now()
    WHERE norm_text = p_norm;
  ELSIF v_outcome = 'failed' THEN
    v_reason := coalesce(p_data->>'reason', 'unknown');
    UPDATE public.synonym_expression_resolution_v1 SET status = 'failed', last_error = left(v_reason || coalesce(': ' || (p_data->>'error'), ''), 500),
      evidence = evidence || p_data, lease_token = NULL, lease_until = NULL, updated_at = now()
    WHERE norm_text = p_norm;
    UPDATE public.synonym_candidate_queue SET dispatch_status = 'not_dispatchable', stage1_status = 'needs_manual_review',
      verification_evidence = verification_evidence || jsonb_build_object('stage_a',
        jsonb_build_object('reason', 'resolver_' || v_reason, 'prepared_at', now(), 'by', 'expression_resolver')),
      updated_at = now()
    WHERE dispatch_status = 'awaiting_parent' AND origin_depth = 0 AND target_kind = v_kind
      AND lower(btrim(target_text)) = p_norm;
    GET DIAGNOSTICS v_n = ROW_COUNT;
  ELSE
    RETURN jsonb_build_object('ok', false, 'error', 'INVALID_OUTCOME');
  END IF;
  RETURN jsonb_build_object('ok', true, 'applied', true, 'outcome', v_outcome, 'candidates', v_n,
    'dispatch', v_dispatch);
END
$function$;

CREATE OR REPLACE FUNCTION public.d10_job_stage2_pull_v1(p_job_id uuid, p_release boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-07: pipeline-supervisor calls it before stage 2 of a job ends. Answers of the resolver for the candidates
-- this job owns (verification_evidence.stage2_job) become items of the job:
--  * word with the parts of speech of its Ordbøkene articles -> one item per part of speech (no other expansion);
--  * expression found in the catalog -> one item;
--  * head word needed (no card) -> the head word is an item of this job; after its Ordbøkene chain the resolver looks
--    the expression up again (d10_expr_resolver_lease_v1) and the next call adds it.
-- added > 0 -> the supervisor runs the chains again; waiting > 0 -> the resolver still works.
-- p_release = true (end of stage 2): C-1114-09 - the owned candidates that are left are PARKED for the next analysis
-- (no child job): verification_evidence.stage2_unfinished; the job report lists them.
DECLARE
  r record;
  v_lex uuid;
  v_add record;
  v_wpos text;
  v_added integer := 0;
  v_waiting integer := 0;
  v_released integer := 0;
  v_marker text := p_job_id::text;
BEGIN
  PERFORM pg_advisory_xact_lock(20261027, 2);   -- the dispatcher's lock

  IF p_release THEN
    -- C-1114-09: no child job - the rest waits for the next analysis of its source (listed in the job report)
    UPDATE public.synonym_candidate_queue c SET
      verification_evidence = (c.verification_evidence - 'stage2_job')
        || jsonb_build_object('stage2_unfinished', p_job_id, 'stage2_unfinished_at', now(),
             'stage2_unfinished_reason', 'resolver_no_answer'),
      updated_at = now()
    WHERE c.verification_evidence->>'stage2_job' = v_marker AND c.dispatch_status = 'awaiting_parent';
    GET DIAGNOSTICS v_released = ROW_COUNT;
    -- in_job candidates keep their record; only the mark of the running stage goes
    UPDATE public.synonym_candidate_queue c SET verification_evidence = c.verification_evidence - 'stage2_job',
      updated_at = now()
    WHERE c.verification_evidence->>'stage2_job' = v_marker;
    RETURN jsonb_build_object('ok', true, 'released', v_released);
  END IF;

  FOR r IN
    SELECT DISTINCT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind,
           x.status, x.expression_id, x.word_pos, x.parent_lemma, x.parent_pos, x.parent_job_id,
           x.evidence->>'stage2_head_item' AS head_item
    FROM public.synonym_candidate_queue c
    LEFT JOIN public.synonym_expression_resolution_v1 x ON x.norm_text = lower(btrim(c.target_text))
    WHERE c.verification_evidence->>'stage2_job' = v_marker AND c.dispatch_status = 'awaiting_parent'
      AND c.source_active AND c.origin_depth = 0
    ORDER BY 1, 2
  LOOP
    IF r.kind = 'expression' AND r.status = 'resolved' AND r.expression_id IS NOT NULL THEN
      SELECT * INTO v_add FROM public.d10_job_stage2_add_item_v1(p_job_id, r.norm, 'expression', r.expression_id,
        NULL, 'expression', 'synonym');
      IF v_add.o_added THEN v_added := v_added + 1; END IF;
    ELSIF r.kind = 'lexeme' AND r.status = 'word_ready' AND coalesce(cardinality(r.word_pos), 0) > 0 THEN
      FOREACH v_wpos IN ARRAY r.word_pos LOOP
        v_lex := NULL;
        SELECT l.id INTO v_lex FROM public.lexemes l
        WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.homograph_key, '') = '' AND l.pos = v_wpos
          AND coalesce(l.dictionary_status, 'active') <> 'excluded'
        ORDER BY l.id LIMIT 1;
        SELECT * INTO v_add FROM public.d10_job_stage2_add_item_v1(p_job_id, r.norm, 'lexeme', NULL,
          v_lex, v_wpos, 'synonym');
        IF v_add.o_added THEN v_added := v_added + 1; END IF;
      END LOOP;
      -- the resolution row is finished unless a candidate of another job still waits for it (the normal path)
      UPDATE public.synonym_expression_resolution_v1 x SET status = 'resolved', parent_job_id = p_job_id, updated_at = now()
      WHERE x.norm_text = r.norm AND x.status = 'word_ready'
        AND NOT EXISTS (SELECT 1 FROM public.synonym_candidate_queue o
          WHERE o.dispatch_status = 'awaiting_parent' AND o.origin_depth = 0 AND o.target_kind = 'lexeme'
            AND lower(btrim(o.target_text)) = r.norm
            AND o.verification_evidence->>'stage2_job' IS DISTINCT FROM v_marker);
    ELSIF r.kind = 'expression' AND r.status = 'parent_needed' AND coalesce(r.parent_lemma, '') <> '' THEN
      v_lex := NULL;
      SELECT l.id INTO v_lex FROM public.lexemes l
      WHERE lower(btrim(l.lemma)) = r.parent_lemma AND coalesce(l.homograph_key, '') = ''
        AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
        AND (r.parent_pos IS NULL OR l.pos = r.parent_pos)
        AND coalesce(l.dictionary_status, 'active') <> 'excluded'
      ORDER BY l.id LIMIT 1;
      SELECT * INTO v_add FROM public.d10_job_stage2_add_item_v1(p_job_id, r.parent_lemma, 'lexeme', NULL,
        v_lex, r.parent_pos, 'head_word');
      IF v_add.o_added THEN v_added := v_added + 1; END IF;
      UPDATE public.synonym_expression_resolution_v1 x SET status = 'parent_waiting', parent_job_id = p_job_id,
        evidence = coalesce(x.evidence, '{}'::jsonb) || jsonb_build_object('stage2_head_item', v_add.o_item_id),
        updated_at = now()
      WHERE x.norm_text = r.norm AND x.status = 'parent_needed';
      v_waiting := v_waiting + 1;
      CONTINUE;
    ELSIF r.status = 'parent_waiting' AND r.parent_job_id = p_job_id AND r.head_item IS NOT NULL
          AND EXISTS (SELECT 1 FROM public.lexeme_processing_items hi
            WHERE hi.id::text = r.head_item AND hi.status IN ('done', 'failed', 'skipped')
              AND coalesce(hi.result_summary->>'promotion_status', '') <> 'promoted')
          AND NOT EXISTS (SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
            WHERE e.job_id = p_job_id AND e.item_id::text = r.head_item AND e.chain = 'ordbokene'
              AND e.status IN ('done', 'no_data')) THEN
      -- C-1114-08 / C-1114-09: the head word did not pass the admission in this job, its Ordbøkene chain never runs:
      -- the expression does not hold the job; it is parked for the next analysis (no child job), listed in the report
      UPDATE public.synonym_candidate_queue c SET
        verification_evidence = (c.verification_evidence - 'stage2_job')
          || jsonb_build_object('stage2_unfinished', p_job_id, 'stage2_unfinished_at', now(),
               'stage2_unfinished_reason', 'head_word_not_admitted'),
        updated_at = now()
      WHERE c.verification_evidence->>'stage2_job' = v_marker AND c.dispatch_status = 'awaiting_parent'
        AND c.target_kind = 'expression' AND lower(btrim(c.target_text)) = r.norm;
      UPDATE public.synonym_expression_resolution_v1 x SET parent_job_id = NULL, updated_at = now()
      WHERE x.norm_text = r.norm AND x.status = 'parent_waiting' AND x.parent_job_id = p_job_id;
      CONTINUE;
    ELSE
      -- not answered yet (queued / processing / retry / waiting for the head word)
      IF r.status IS NULL OR r.status IN ('queued', 'processing', 'retry_wait', 'parent_waiting', 'parent_needed',
                                           'word_ready') THEN
        v_waiting := v_waiting + 1;
      END IF;
      CONTINUE;
    END IF;

    -- processed in THIS job (as the targets added at the start of stage 2)
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job', child_job_id = p_job_id,
      dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      verification_evidence = c.verification_evidence || jsonb_build_object('in_job_stage2', p_job_id,
        'in_job_stage2_from', 'resolver')
    WHERE c.verification_evidence->>'stage2_job' = v_marker AND c.dispatch_status = 'awaiting_parent'
      AND c.target_kind = r.kind AND lower(btrim(c.target_text)) = r.norm;
  END LOOP;

  IF v_added > 0 THEN
    UPDATE public.lexeme_processing_jobs j SET
      total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
      updated_at = now()
    WHERE j.id = p_job_id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'added', v_added, 'waiting', v_waiting);
END
$function$;

CREATE OR REPLACE FUNCTION public.d10_job_stage2_synonyms_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-05 (decided 14.11.2026): called once by pipeline-supervisor when stage 1 of a job is completed
-- (summary.job_stage = 2 already written). Collects the synonyms of the stage-1 items (NAOB for expressions,
-- Bokmålsordboka for every part of speech of the words, POS clones included) and adds their targets as items of
-- THE SAME job; they go through the full chain in stage 2 and create nothing themselves (d10_item_stage2_v1).
--  * word with cards: the main card of the source's part of speech (expected_pos, Bokmål); a NAOB candidate has
--    no part of speech -> every main card of the word (as the child job did); no card of that part of speech ->
--    every main card;
--  * expression in the catalog: one item;
--  * already an item of this job (a stage-1 word): no new item, the candidate counts as processed here;
--  * C-1114-07: Bokmål word without a card -> item of this job with the part of speech of its source (expected_pos);
--    NAOB word without a card / expression not in the catalog -> the resolver, the candidate is OWNED by this job
--    (verification_evidence.stage2_job) and d10_job_stage2_pull_v1 takes the answer into this job.
-- Idempotent (summary.stage2_synonyms_at). Synonym pipeline off -> only collected, nothing added.
DECLARE
  v_job public.lexeme_processing_jobs%rowtype;
  v_cfg public.synonym_pipeline_config%rowtype;
  v_collected integer := 0;
  v_bm jsonb := '{}'::jsonb;
  r record;
  v_card record;
  v_item uuid;
  v_known integer;
  v_resolution text;
  v_items integer := 0;
  v_targets integer := 0;
  v_existing integer := 0;
  v_resolver integer := 0;
  v_cands integer := 0;
  v_n integer;
  v_statuses constant text[] := ARRAY['pending', 'enrichment_done', 'skipped_ready', 'in_child_job'];
  v_result jsonb;
  v_wpos text;
  v_add record;
BEGIN
  SELECT * INTO v_job FROM public.lexeme_processing_jobs WHERE id = p_job_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;
  IF coalesce(v_job.input_type, '') = 'synonym_candidate' THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'synonym_child_job');
  END IF;
  IF coalesce(v_job.summary, '{}'::jsonb) ? 'stage2_synonyms_at' THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'already_done', 'stage2_synonyms', v_job.summary->'stage2_synonyms');
  END IF;
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  -- the same lock as d10_synonym_dispatch_v1: the global dispatcher cannot take the fresh 'pending' candidates
  -- of this job between their collection and their injection here
  PERFORM pg_advisory_xact_lock(20261027, 2);

  v_collected := public.d10_synonym_collect_job_v1(p_job_id);
  BEGIN
    v_bm := public.d10_synonym_bm_collect_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_bm := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;

  IF v_cfg.pipeline_enabled THEN
    -- C-1114-09: a synonym parked by an earlier analysis (stage2_unfinished) and collected again now is processed
    -- again from the start (the resolver row decides whether it has to look it up again)
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'pending', stage1_status = 'candidate',
      verification_evidence = (c.verification_evidence - 'stage2_unfinished' - 'stage2_unfinished_at'
        - 'stage2_unfinished_reason') || jsonb_build_object('stage2_unparked', p_job_id),
      updated_at = now()
    WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
      AND c.dispatch_status = 'awaiting_parent' AND c.verification_evidence ? 'stage2_unfinished';
    FOR r IN
      SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind,
             array_agg(DISTINCT c.expected_pos) FILTER (WHERE c.expected_pos IS NOT NULL) AS poss,
             bool_or(c.expected_pos IS NULL) AS any_free
      FROM public.synonym_candidate_queue c
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND c.pipeline_version = v_cfg.pipeline_version AND c.target_kind IS NOT NULL
        AND c.dispatch_status = ANY (v_statuses)
      GROUP BY 1, 2
      ORDER BY 1, 2
    LOOP
      IF r.kind = 'expression' THEN
        SELECT x.id, x.normalized_key, x.verification_status INTO v_card
        FROM public.expression_catalog x WHERE x.normalized_key = r.norm
        ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
        IF NOT FOUND THEN
          -- as d10_synonym_dispatch_v1: an expression not in the catalog goes to the expression resolver first
          v_resolution := NULL;
          INSERT INTO public.synonym_expression_resolution_v1 AS x (norm_text, status)
          VALUES (r.norm, 'queued')
          ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', attempts = 0, rounds = 0,
            next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
          WHERE x.status IN ('failed', 'resolved')
          RETURNING x.status INTO v_resolution;
          IF v_resolution IS NULL THEN
            SELECT x.status INTO v_resolution FROM public.synonym_expression_resolution_v1 x WHERE x.norm_text = r.norm;
          END IF;
          UPDATE public.synonym_candidate_queue c SET
            dispatch_status = CASE WHEN v_resolution = 'explanation' THEN 'not_dispatchable' ELSE 'awaiting_parent' END,
            stage1_status = CASE WHEN v_resolution = 'explanation' THEN 'rejected' ELSE 'awaiting_target_resolution' END,
            verification_evidence = CASE WHEN v_resolution = 'explanation'
              THEN c.verification_evidence || jsonb_build_object('stage_a',
                jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver'))
              -- C-1114-07: owned by this job (the resolver answer comes back here)
              ELSE c.verification_evidence || jsonb_build_object('stage2_job', p_job_id) END,
            updated_at = now()
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'expression';
          v_resolver := v_resolver + 1;
          CONTINUE;
        END IF;
        IF EXISTS (SELECT 1 FROM public.lexeme_processing_items o
                   WHERE o.job_id = p_job_id AND o.expression_id = v_card.id) THEN
          v_existing := v_existing + 1;
        ELSE
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (p_job_id, v_card.id, NULL, r.norm, r.norm, v_card.normalized_key, r.norm,
            'expression', 'expression', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
              'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'expression_in_catalog', true))
          RETURNING id INTO v_item;
          INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
          VALUES (v_item, p_job_id, 'synonym', r.norm, 'expression');
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT p_job_id, v_item, NULL, s, 'lemma', v_card.normalized_key, r.norm, 'expression', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END IF;
      ELSE
        SELECT count(*) INTO v_known FROM public.lexemes l
        WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.homograph_key, '') = ''
          AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown');
        IF v_known = 0 AND coalesce(cardinality(r.poss), 0) > 0 THEN
          -- C-1114-07: a Bokmål synonym word without a card: one item per part of speech of its source
          FOREACH v_wpos IN ARRAY r.poss LOOP
            SELECT * INTO v_add FROM public.d10_job_stage2_add_item_v1(p_job_id, r.norm, 'lexeme', NULL, NULL,
              v_wpos, 'synonym');
            IF v_add.o_added THEN v_items := v_items + 1; ELSE v_existing := v_existing + 1; END IF;
          END LOOP;
        ELSIF v_known = 0 THEN
          -- as d10_synonym_dispatch_v1: a word without a card goes to the resolver (its Ordbøkene articles)
          INSERT INTO public.synonym_expression_resolution_v1 AS x (norm_text, status, kind)
          VALUES (r.norm, 'queued', 'word')
          ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', kind = 'word', attempts = 0, rounds = 0,
            next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
          WHERE x.status IN ('failed', 'resolved');
          UPDATE public.synonym_candidate_queue c SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now(),
            verification_evidence = c.verification_evidence || jsonb_build_object('stage2_job', p_job_id)
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'lexeme';
          v_resolver := v_resolver + 1;
          CONTINUE;
        ELSE
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (r.any_free OR coalesce(cardinality(r.poss), 0) = 0 OR l.pos = ANY (r.poss)
                 OR NOT EXISTS (SELECT 1 FROM public.lexemes l2
                   WHERE lower(btrim(l2.lemma)) = r.norm AND coalesce(l2.homograph_key, '') = ''
                     AND l2.pos = ANY (r.poss)))
          ORDER BY l.pos, l.id
        LOOP
          IF EXISTS (SELECT 1 FROM public.lexeme_processing_items o
                     WHERE o.job_id = p_job_id
                       AND (o.lexeme_id = v_card.id OR o.result_summary->>'resolved_lexeme_id' = v_card.id::text)) THEN
            v_existing := v_existing + 1;
            CONTINUE;
          END IF;
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (p_job_id, NULL, NULL, r.norm, r.norm, lower(btrim(v_card.lemma)), r.norm,
            v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
              'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2,
              'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
          RETURNING id INTO v_item;
          INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
          VALUES (v_item, p_job_id, 'synonym', r.norm, 'lexeme');
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT p_job_id, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), r.norm, 'token', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END LOOP;
        END IF;
      END IF;

      -- the target is processed in THIS job (child_job_id = this job); d10_synonym_after_job_v1 records it at the end
      UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job', child_job_id = p_job_id,
        dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
        verification_evidence = (coalesce(c.verification_evidence, '{}'::jsonb) - 'force_dispatch_job')
          || jsonb_build_object('in_job_stage2', p_job_id, 'in_job_stage2_from', c.dispatch_status)
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
        AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = r.kind;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_cands := v_cands + v_n;
      v_targets := v_targets + 1;
    END LOOP;
  END IF;

  v_result := jsonb_build_object('collected_naob', v_collected, 'bm', v_bm,
    'pipeline_enabled', v_cfg.pipeline_enabled, 'targets', v_targets, 'candidates', v_cands,
    'items_added', v_items, 'already_in_job', v_existing, 'to_resolver', v_resolver);
  UPDATE public.lexeme_processing_jobs j SET
    total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
    summary = coalesce(j.summary, '{}'::jsonb) || jsonb_build_object('stage2_synonyms_at', now(),
      'stage2_synonyms', v_result),
    updated_at = now()
  WHERE j.id = p_job_id;
  RETURN jsonb_build_object('ok', true) || v_result;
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

  RETURN QUERY SELECT DISTINCT o.lemma, o.kind, o.reason, o.detail, o.lexeme_id FROM d10_jp_out o
    ORDER BY o.reason, o.lemma;
END;
$function$;
