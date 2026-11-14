-- 20261114140000_d10_job_stage2_resolver_v1  (C-1114-07, decided 14.11.2026)
-- Stage 2: ALL synonyms of the stage-1 items are processed in the same job.
--  * Bokmål synonym word without a card -> item of this job with the part of speech of its source (expected_pos).
--  * NAOB synonym word without a card / expression not in the catalog -> the resolver as before, but the candidate
--    is owned by the job (verification_evidence.stage2_job). The resolver no longer sends owned candidates to child
--    jobs; d10_job_stage2_pull_v1 takes its answers into the job: words -> one item per part of speech of their
--    Ordbøkene articles; expression found -> one item; head word needed -> the head word is an item of this job and
--    the expression is looked up again after its Ordbøkene chain. p_release (time limit of the supervisor) gives the
--    rest back to the old path.
--  * Part-of-speech rule for synonym pairs of an EXPRESSION source: it only removes cards of another part of speech
--    of the same word when the word HAS a card of the expression's part of speech; otherwise the pair goes to the
--    meaning check (translations, definitions, substitution). Word sources: unchanged.
-- Function bodies are the live texts of 14.11.2026 (backup 538) / migration 20261114130000 with marked lines added.

ALTER TABLE private.d10_job_stage2_items_v1 DROP CONSTRAINT IF EXISTS d10_job_stage2_items_v1_origin_check;
ALTER TABLE private.d10_job_stage2_items_v1 ADD CONSTRAINT d10_job_stage2_items_v1_origin_check
  CHECK (origin IN ('synonym', 'head_word'));

CREATE OR REPLACE FUNCTION public.d10_resolution_owned_v1(p_norm text, p_kind text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1114-07: a resolver answer for this text belongs to stage 2 of a job (d10_job_stage2_pull_v1 takes it)
  SELECT EXISTS (SELECT 1 FROM public.synonym_candidate_queue c
                 WHERE c.dispatch_status = 'awaiting_parent' AND c.origin_depth = 0 AND c.target_kind = p_kind
                   AND lower(btrim(c.target_text)) = p_norm AND c.verification_evidence ? 'stage2_job');
$function$;

CREATE OR REPLACE FUNCTION public.d10_job_stage2_add_item_v1(p_job_id uuid, p_norm text, p_kind text,
  p_expression_id uuid, p_lexeme_id uuid, p_pos text, p_origin text, OUT o_item_id uuid, OUT o_added boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-07: one item of stage 2 (the same shape as the synonym child jobs made); an item that is already in the job
-- is reused (o_added = false)
DECLARE
  v_key text;
  v_lemma text;
BEGIN
  o_added := false;
  IF p_kind = 'expression' THEN
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id AND o.expression_id = p_expression_id LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    SELECT x.normalized_key INTO v_key FROM public.expression_catalog x WHERE x.id = p_expression_id;
    v_key := coalesce(v_key, p_norm);
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, p_expression_id, NULL, p_norm, p_norm, v_key, p_norm, 'expression', 'expression', 'pending',
      'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'expression_in_catalog', true,
        'stage2_origin', p_origin))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, NULL, s, 'lemma', v_key, p_norm, 'expression', 'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  ELSIF p_lexeme_id IS NOT NULL THEN
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id
      AND (o.lexeme_id = p_lexeme_id OR o.result_summary->>'resolved_lexeme_id' = p_lexeme_id::text) LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    SELECT l.lemma INTO v_lemma FROM public.lexemes l WHERE l.id = p_lexeme_id;
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, NULL, NULL, p_norm, p_norm, lower(btrim(v_lemma)), p_norm, p_pos, 'token', 'pending',
      'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'stage2_origin', p_origin,
        'resolved_lexeme_id', p_lexeme_id, 'resolved_lemma', v_lemma, 'resolved_pos', p_pos))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, p_lexeme_id, s, 'lemma', lower(btrim(v_lemma)), p_norm, 'token', 'pending', 0, 3,
      '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  ELSE
    -- a word without a card: one item WITH a part of speech (from the source or from its Ordbøkene articles)
    SELECT o.id INTO o_item_id FROM public.lexeme_processing_items o
    WHERE o.job_id = p_job_id AND o.match_type = 'token' AND lower(btrim(o.normalized_lemma)) = p_norm
      AND o.pos IS NOT DISTINCT FROM p_pos LIMIT 1;
    IF o_item_id IS NOT NULL THEN RETURN; END IF;
    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (p_job_id, NULL, NULL, p_norm, p_norm, p_norm, p_norm, p_pos, 'token', 'pending', 'source_checks', 0, 3,
      jsonb_build_object('ingestion_version', 'd10_job_stage2_v1', 'match_strategy', 'synonym_candidate',
        'origin_type', 'synonym_candidate', 'origin_depth', 1, 'job_stage', 2, 'stage2_origin', p_origin,
        'pos_basis', CASE WHEN p_origin = 'head_word' THEN 'expression_article' ELSE 'source_or_ordbokene' END))
    RETURNING id INTO o_item_id;
    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT p_job_id, o_item_id, NULL, s, 'lemma', p_norm, p_norm, 'token', 'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
  END IF;
  INSERT INTO private.d10_job_stage2_items_v1 (item_id, job_id, origin, target_norm, target_kind)
  VALUES (o_item_id, p_job_id, CASE WHEN p_origin = 'head_word' THEN 'head_word' ELSE 'synonym' END, p_norm, p_kind)
  ON CONFLICT (item_id) DO NOTHING;
  o_added := true;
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
      AND NOT (verification_evidence ? 'stage2_job');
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

CREATE OR REPLACE FUNCTION public.d10_expr_resolver_parent_jobs_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cfg public.synonym_pipeline_config%rowtype;
  v_today integer;
  v_job uuid;
  v_user text;
  v_head record;
  v_card record;
  v_item uuid;
  v_items integer := 0;
  v_known integer;
  v_unready integer;
  v_pos integer := 0;
  v_failed integer := 0;
  v_word record;
  v_wpos text;
  v_words integer := 0;
  v_accepted constant text[] := ARRAY['multi_source','usage_verified','authoritative','verified',
    'source_verified','multi_source_verified'];
BEGIN
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  IF NOT v_cfg.pipeline_enabled THEN RETURN jsonb_build_object('ok', true, 'job', NULL, 'reason', 'pipeline_disabled'); END IF;
  PERFORM pg_advisory_xact_lock(20261027, 2);   -- the dispatcher's lock
  IF NOT EXISTS (SELECT 1 FROM public.synonym_expression_resolution_v1 WHERE status IN ('parent_needed', 'word_ready')) THEN
    RETURN jsonb_build_object('ok', true, 'job', NULL);
  END IF;
  SELECT count(*) INTO v_today FROM public.lexeme_processing_jobs j
  WHERE j.input_type = 'synonym_candidate' AND j.created_at > now() - interval '24 hours';
  IF v_today >= v_cfg.daily_job_limit THEN
    RETURN jsonb_build_object('ok', true, 'job', NULL, 'reason', 'daily_limit');
  END IF;

  -- D10 29.10.2026 (agreed): the head word goes with the part of speech of the
  -- article the expression lives in (folde -> verb). Without it a word with
  -- several articles (folde, strekke) stopped at the gate with
  -- unknown_pos_requires_review. Only cards of THAT part of speech count.
  FOR v_head IN
    SELECT DISTINCT r.parent_lemma AS lemma, r.parent_pos AS pos FROM public.synonym_expression_resolution_v1 r
    WHERE r.status = 'parent_needed' AND coalesce(r.parent_lemma, '') <> ''
      -- C-1114-07: the head word of an expression owned by stage 2 of a job is added to that job
      AND NOT public.d10_resolution_owned_v1(r.norm_text, 'expression')
    ORDER BY 1, 2 LIMIT 50
  LOOP
    SELECT count(*) FILTER (WHERE NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted))),
           count(*)
      INTO v_unready, v_known
    FROM public.lexemes l
    WHERE lower(btrim(l.lemma)) = v_head.lemma AND coalesce(l.homograph_key, '') = ''
      AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
      AND (v_head.pos IS NULL OR l.pos = v_head.pos);
    IF v_known > 0 AND v_unready = 0 THEN
      -- ready cards (of this part of speech) exist, none bound to the article of the expression
      UPDATE public.synonym_expression_resolution_v1 SET status = 'failed', last_error = 'head_word_other_article',
        updated_at = now()
      WHERE status = 'parent_needed' AND parent_lemma = v_head.lemma AND parent_pos IS NOT DISTINCT FROM v_head.pos;
      UPDATE public.synonym_candidate_queue c SET dispatch_status = 'not_dispatchable', stage1_status = 'needs_manual_review',
        verification_evidence = c.verification_evidence || jsonb_build_object('stage_a',
          jsonb_build_object('reason', 'resolver_head_word_other_article', 'prepared_at', now(), 'by', 'expression_resolver')),
        updated_at = now()
      FROM public.synonym_expression_resolution_v1 r
      WHERE r.parent_lemma = v_head.lemma AND r.parent_pos IS NOT DISTINCT FROM v_head.pos
        AND r.status = 'failed' AND r.last_error = 'head_word_other_article'
        AND c.dispatch_status = 'awaiting_parent' AND c.target_kind = 'expression'
        AND lower(btrim(c.target_text)) = r.norm_text;
      v_failed := v_failed + 1;
      CONTINUE;
    END IF;

    IF v_job IS NULL THEN
      SELECT j.user_id INTO v_user
      FROM public.synonym_expression_resolution_v1 r
      JOIN public.synonym_candidate_queue c ON lower(btrim(c.target_text)) = r.norm_text AND c.target_kind = 'expression'
      JOIN public.lexeme_processing_jobs j ON j.id = c.source_job_id
      WHERE r.status = 'parent_needed' AND r.parent_lemma = v_head.lemma
      ORDER BY c.created_at LIMIT 1;
      INSERT INTO public.lexeme_processing_jobs (user_id, input_type, input_text, status,
        total_items, done_items, partial_items, failed_items, skipped_items, summary, created_at, updated_at)
      VALUES (v_user, 'synonym_candidate', '', 'pending', 0, 0, 0, 0, 0,
        jsonb_build_object('created_by', 'd10_expr_resolver_parent_jobs_v1', 'origin_type', 'synonym_candidate',
          'origin_depth', 1, 'pipeline_version', v_cfg.pipeline_version, 'purpose', 'expression_head_words',
          'ingestion_version', 'd10_expression_resolver_v1'), now(), now())
      RETURNING id INTO v_job;
    END IF;

    IF v_known > 0 THEN
      FOR v_card IN
        SELECT l.id, l.lemma, l.pos FROM public.lexemes l
        WHERE lower(btrim(l.lemma)) = v_head.lemma AND coalesce(l.homograph_key, '') = ''
          AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
          AND (v_head.pos IS NULL OR l.pos = v_head.pos)
          AND NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted))
        ORDER BY l.pos, l.id
      LOOP
        INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
          normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
        VALUES (v_job, NULL, NULL, v_head.lemma, v_head.lemma, lower(btrim(v_card.lemma)), v_head.lemma,
          v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
          jsonb_build_object('ingestion_version', 'd10_expression_resolver_v1', 'token_start', v_pos, 'token_end', v_pos,
            'match_strategy', 'expression_head_word', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
            'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
        RETURNING id INTO v_item;
        INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
          query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
        SELECT v_job, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), v_head.lemma, 'token', 'pending', 0, 3,
          '{}'::jsonb, '[]'::jsonb, 1
        FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
        v_items := v_items + 1;
      END LOOP;
    ELSE
      -- no card of this part of speech yet: one item WITH the article's part
      -- of speech (NULL only when the article did not give one)
      INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
        normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
      VALUES (v_job, NULL, NULL, v_head.lemma, v_head.lemma, v_head.lemma, v_head.lemma,
        v_head.pos, 'token', 'pending', 'source_checks', 0, 3,
        jsonb_build_object('ingestion_version', 'd10_expression_resolver_v1', 'token_start', v_pos, 'token_end', v_pos,
          'match_strategy', 'expression_head_word', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
          'head_word_pos_from_article', v_head.pos))
      RETURNING id INTO v_item;
      INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
        query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
      SELECT v_job, v_item, NULL, s, 'lemma', v_head.lemma, v_head.lemma, 'token', 'pending', 0, 3,
        '{}'::jsonb, '[]'::jsonb, 1
      FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
      v_items := v_items + 1;
    END IF;
    v_pos := v_pos + 1;
    UPDATE public.synonym_expression_resolution_v1 SET status = 'parent_waiting', parent_job_id = v_job, updated_at = now()
    WHERE status = 'parent_needed' AND parent_lemma = v_head.lemma AND parent_pos IS NOT DISTINCT FROM v_head.pos
      AND NOT public.d10_resolution_owned_v1(norm_text, 'expression');  -- C-1114-07
  END LOOP;

  -- D10 29.10.2026 (agreed): synonym WORDS without a card, with the parts of
  -- speech the resolver read from their Ordbøkene articles: one item per part
  -- of speech in the same child job; their candidates wait in this job.
  FOR v_word IN
    SELECT r.norm_text, r.word_pos FROM public.synonym_expression_resolution_v1 r
    WHERE r.status = 'word_ready' AND r.kind = 'word' AND coalesce(cardinality(r.word_pos), 0) > 0
      -- C-1114-07: a word owned by stage 2 of a job is added to that job (d10_job_stage2_pull_v1)
      AND NOT public.d10_resolution_owned_v1(r.norm_text, 'lexeme')
    ORDER BY r.updated_at LIMIT 50
  LOOP
    IF v_job IS NULL THEN
      SELECT j.user_id INTO v_user
      FROM public.synonym_candidate_queue c JOIN public.lexeme_processing_jobs j ON j.id = c.source_job_id
      WHERE lower(btrim(c.target_text)) = v_word.norm_text AND c.target_kind = 'lexeme'
      ORDER BY c.created_at LIMIT 1;
      INSERT INTO public.lexeme_processing_jobs (user_id, input_type, input_text, status,
        total_items, done_items, partial_items, failed_items, skipped_items, summary, created_at, updated_at)
      VALUES (v_user, 'synonym_candidate', '', 'pending', 0, 0, 0, 0, 0,
        jsonb_build_object('created_by', 'd10_expr_resolver_parent_jobs_v1', 'origin_type', 'synonym_candidate',
          'origin_depth', 1, 'pipeline_version', v_cfg.pipeline_version, 'purpose', 'expression_head_words',
          'ingestion_version', 'd10_expression_resolver_v1'), now(), now())
      RETURNING id INTO v_job;
    END IF;
    FOREACH v_wpos IN ARRAY v_word.word_pos LOOP
      INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
        normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
      VALUES (v_job, NULL, NULL, v_word.norm_text, v_word.norm_text, v_word.norm_text, v_word.norm_text,
        v_wpos, 'token', 'pending', 'source_checks', 0, 3,
        jsonb_build_object('ingestion_version', 'd10_synonym_pos_rules_v1', 'token_start', v_pos, 'token_end', v_pos,
          'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
          'pos_from_ordbokene_articles', v_word.word_pos))
      RETURNING id INTO v_item;
      INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
        query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
      SELECT v_job, v_item, NULL, s, 'lemma', v_word.norm_text, v_word.norm_text, 'token', 'pending', 0, 3,
        '{}'::jsonb, '[]'::jsonb, 1
      FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
      v_items := v_items + 1;
    END LOOP;
    v_pos := v_pos + 1;
    UPDATE public.synonym_candidate_queue SET dispatch_status = 'in_child_job', child_job_id = v_job,
      dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now()
    WHERE dispatch_status = 'awaiting_parent' AND origin_depth = 0 AND target_kind = 'lexeme'
      AND lower(btrim(target_text)) = v_word.norm_text;
    UPDATE public.synonym_expression_resolution_v1 SET status = 'resolved', parent_job_id = v_job, updated_at = now()
    WHERE norm_text = v_word.norm_text;
    v_words := v_words + 1;
  END LOOP;

  IF v_job IS NOT NULL THEN
    UPDATE public.lexeme_processing_jobs j SET
      total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = v_job),
      input_text = coalesce((SELECT string_agg(DISTINCT lower(btrim(i.normalized_lemma)), E'\\n')
                    FROM public.lexeme_processing_items i WHERE i.job_id = v_job), ''),
      summary = j.summary || jsonb_build_object('total_items',
        (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = v_job)),
      updated_at = now()
    WHERE j.id = v_job;
  END IF;
  RETURN jsonb_build_object('ok', true, 'job', v_job, 'items', v_items, 'head_word_other_article', v_failed,
    'words', v_words);
END
$function$;

CREATE OR REPLACE FUNCTION public.d10_expr_resolver_lease_v1(p_limit integer DEFAULT 5)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_rows jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(20261029, 1);
  UPDATE public.synonym_expression_resolution_v1 r SET status = 'queued', updated_at = now()
  WHERE r.status = 'parent_waiting'
    AND (r.parent_job_id IS NULL OR EXISTS (
      SELECT 1 FROM public.lexeme_processing_jobs j
      WHERE j.id = r.parent_job_id AND j.status IN ('completed', 'needs_manual_review', 'failed', 'cancelled'))
      -- C-1114-07: the head word is an item of stage 2 of a running job: its Ordbøkene chain has run
      OR EXISTS (SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE r.evidence ? 'stage2_head_item' AND e.job_id = r.parent_job_id
          AND e.item_id::text = r.evidence->>'stage2_head_item' AND e.chain = 'ordbokene'
          AND e.status IN ('done', 'no_data')));

  WITH picked AS (
    SELECT r.norm_text FROM public.synonym_expression_resolution_v1 r
    WHERE r.status = 'queued'
       OR (r.status = 'retry_wait' AND coalesce(r.next_attempt_at, now()) <= now())
       OR (r.status = 'processing' AND r.lease_until <= now())
    ORDER BY r.updated_at
    LIMIT least(greatest(coalesce(p_limit, 5), 1), 20)
    FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE public.synonym_expression_resolution_v1 r
    SET status = 'processing', lease_token = gen_random_uuid(), lease_until = now() + interval '5 minutes',
        attempts = r.attempts + 1, updated_at = now()
    FROM picked WHERE r.norm_text = picked.norm_text
    RETURNING r.norm_text, r.lease_token, r.rounds, r.attempts, r.kind
  )
  SELECT coalesce(jsonb_agg(to_jsonb(upd)), '[]'::jsonb) INTO v_rows FROM upd;
  RETURN jsonb_build_object('ok', true, 'rows', v_rows);
END
$function$;

CREATE OR REPLACE FUNCTION public.d10_synonym_prepare_candidate_v1(p_candidate_id uuid, p_dry_run boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  c public.synonym_candidate_queue%rowtype;
  v_src_lemma text;
  v_src_lexeme uuid;
  v_src_pos text;
  v_src_tr jsonb;
  v_src_sense uuid;
  v_src jsonb;
  v_t jsonb;
  v_card record;
  v_art bigint;
  v_arts bigint[];
  v_payload jsonb;
  v_defs text[];
  v_tr jsonb;
  v_pairs jsonb := '[]'::jsonb;
  v_pair jsonb;
  v_status text;
  v_reason text;
  v_sense uuid;
  v_snapshot jsonb;
  v_hash text;
  v_open integer;
  v_written integer := 0;
  v_reset integer := 0;
  v_keys text[] := '{}';
  v_key text;
  v_explanation boolean := false;
BEGIN
  SELECT * INTO c FROM public.synonym_candidate_queue WHERE id = p_candidate_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'CANDIDATE_NOT_FOUND'); END IF;
  IF NOT c.source_active THEN
    UPDATE public.synonym_pair_v1 SET status='superseded',published=false,lease_token=NULL,lease_until=NULL,updated_at=now()
    WHERE candidate_id=c.id AND status<>'superseded';
    RETURN jsonb_build_object('ok',true,'skipped','source_withdrawn');
  END IF;
  IF c.dispatch_status IN ('enrichment_done','skipped_ready') THEN
    c.target_entity_ids := public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)),c.target_kind);
    UPDATE public.synonym_candidate_queue SET target_entity_ids=c.target_entity_ids WHERE id=c.id;
  END IF;
  IF c.dispatch_status NOT IN ('enrichment_done', 'skipped_ready') THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'not_ready', 'dispatch_status', c.dispatch_status);
  END IF;

  -- source side
  IF c.source_entity_type = 'expression' THEN
    SELECT x.lemma, x.lexeme_id INTO v_src_lemma, v_src_lexeme FROM public.expression_catalog x WHERE x.id = c.source_entity_id;
  ELSE
    SELECT l.lemma, l.id INTO v_src_lemma, v_src_lexeme FROM public.lexemes l WHERE l.id = c.source_entity_id;
  END IF;
  v_src_pos := public.d10_synonym_source_pos_v1(c.source_entity_type, c.source_entity_id);
  SELECT coalesce(jsonb_object_agg(t.language_code, t.translation), '{}'::jsonb) INTO v_src_tr
  FROM public.get_canonical_lexeme_translations_v1(CASE WHEN v_src_lexeme IS NULL THEN '{}'::uuid[] ELSE ARRAY[v_src_lexeme] END) t;
  v_src := jsonb_build_object('entity_type', c.source_entity_type, 'entity_id', c.source_entity_id,
    'lemma', v_src_lemma, 'part_of_speech', v_src_pos, 'definition_nb', c.naob_gloss,
    'context_label', c.context_label, 'naob_slug', c.naob_slug, 'anchor_id', c.source_sense_anchor,
    'translations', v_src_tr, 'examples_nb', public.d10_synonym_examples_v1(c.source_entity_type,c.source_entity_id), 'sense_context',
      -- D10_synonym_sibling_context_v1: a sibling candidate uses its OWN article and sense, not the head word's gloss
      CASE WHEN coalesce(c.source_sense_anchor, '') LIKE 'sib:%'
        THEN private.synonym_sibling_context_v1(CASE WHEN (c.verification_evidence->>'source_article_id') ~ '^[0-9]+$'
               THEN (c.verification_evidence->>'source_article_id')::bigint END, c.naob_gloss)
        ELSE public.d10_synonym_source_context_v1(c.bm_gloss_id) END);

  IF NOT p_dry_run AND coalesce(btrim(c.naob_gloss), '') <> '' THEN
    INSERT INTO public.semantic_senses AS s (entity_type, entity_id, semantic_pos, source, source_article_id,
      source_sense_key, definition, context_label, definition_hash, evidence)
    VALUES (c.source_entity_type, c.source_entity_id, v_src_pos, CASE WHEN c.bm_gloss_id IS NOT NULL THEN 'Ordbokene' ELSE 'NAOB' END, coalesce(c.naob_slug, '?'),
      coalesce(nullif(c.source_sense_anchor, ''), 'gloss:' || c.gloss_id::text), c.naob_gloss, c.context_label,
      md5(c.naob_gloss), jsonb_build_object('gloss_id', c.gloss_id, 'by', 'd10_synonym_prepare_candidate_v1'))
    ON CONFLICT (source, source_article_id, source_sense_key) DO UPDATE SET
      definition = EXCLUDED.definition, context_label = EXCLUDED.context_label,
      definition_hash = EXCLUDED.definition_hash, semantic_pos = EXCLUDED.semantic_pos, updated_at = now()
    RETURNING s.id INTO v_src_sense;
    UPDATE public.synonym_candidate_queue SET source_sense_id = v_src_sense,
      source_semantic_pos = coalesce(v_src_pos, source_semantic_pos), updated_at = now()
    WHERE id = c.id AND source_sense_id IS DISTINCT FROM v_src_sense;
  END IF;

  -- target side: every card of the target (not excluded), every article of it
  FOR v_t IN SELECT e FROM jsonb_array_elements(c.target_entity_ids) e LOOP
    FOR v_card IN
      SELECT CASE WHEN v_t->>'entity_type' = 'expression' THEN 'expression' ELSE 'lexeme' END AS etype,
             (v_t->>'id')::uuid AS eid,
             coalesce(l.id, x.lexeme_id) AS card_lexeme,
             coalesce(l.lemma, x.lemma) AS lemma,
             -- D10 29.10.2026: an expression gets its semantic part of speech (first word)
             CASE WHEN v_t->>'entity_type' = 'expression' THEN public.d10_expression_semantic_pos_v1(x.lemma)
                  ELSE nullif(l.pos, '') END AS pos,
             coalesce(l.homograph_key, '') AS hk,
             coalesce(l.dictionary_status, 'active') AS dstatus,
             (x.verification_evidence->'Ordbokene'->>'article_id') AS expr_article
      FROM (SELECT 1) one
      LEFT JOIN public.lexemes l ON v_t->>'entity_type' = 'lexeme' AND l.id = (v_t->>'id')::uuid
      LEFT JOIN public.expression_catalog x ON v_t->>'entity_type' = 'expression' AND x.id = (v_t->>'id')::uuid
    LOOP
      CONTINUE WHEN v_card.lemma IS NULL OR v_card.dstatus = 'excluded';
      SELECT coalesce(jsonb_object_agg(t.language_code, t.translation), '{}'::jsonb) INTO v_tr
      FROM public.get_canonical_lexeme_translations_v1(CASE WHEN v_card.card_lexeme IS NULL THEN '{}'::uuid[] ELSE ARRAY[v_card.card_lexeme] END) t;
      v_arts := CASE WHEN v_card.etype = 'expression'
        THEN CASE WHEN v_card.expr_article ~ '^\\d+$' THEN ARRAY[v_card.expr_article::bigint] ELSE '{}'::bigint[] END
        ELSE public.d10_lexeme_article_ids_v1(v_card.eid) END;
      IF coalesce(array_length(v_arts, 1), 0) = 0 THEN v_arts := ARRAY[NULL::bigint]; END IF;
      FOREACH v_art IN ARRAY v_arts LOOP
        v_defs := NULL; v_payload := NULL; v_status := 'queued'; v_reason := NULL;
        IF v_art IS NOT NULL THEN
          SELECT k.payload INTO v_payload FROM public.ordbokene_article_cache k
          WHERE k.article_id = v_art AND lower(k.dictionary_code) = 'bm' ORDER BY k.updated_at DESC LIMIT 1;
          IF v_payload IS NULL THEN v_status := 'waiting_article_cache';
          ELSE v_defs := public.d10_synonym_target_definitions_v1(v_payload); END IF;
        ELSE
          SELECT array_agg(d.definition ORDER BY d.source_entry_id NULLS LAST) INTO v_defs
          FROM public.entity_definitions d
          WHERE d.lexeme_id = v_card.card_lexeme AND d.expression_id IS NULL AND d.language_code = 'nb'
            AND coalesce(btrim(d.definition), '') <> '';
        END IF;

        IF v_status='queued' AND (NOT private.synonym_card_ready_v1(c.source_entity_type,c.source_entity_id)
          OR NOT private.synonym_card_ready_v1(v_card.etype,v_card.eid)) THEN
          v_status:='needs_manual_review'; v_reason:='standard_enrichment_not_ready';
        END IF;
        -- cheap rules
        IF v_card.eid = c.source_entity_id OR (v_src_lexeme IS NOT NULL AND v_card.card_lexeme = v_src_lexeme) THEN
          v_status := 'rejected_rule'; v_reason := 'self_relation';
        -- an expression's semantic part of speech is a guess: never a rule (the verifier sees it)
        ELSIF v_card.etype = 'lexeme' AND (v_card.pos IS NULL OR v_card.pos = 'unknown') THEN
          v_status := 'needs_manual_review'; v_reason := 'target_pos_unknown';
        -- the rule needs a card on the target side (its part of speech is known for sure)
        ELSIF v_card.etype = 'lexeme' AND v_src_pos IS NOT NULL
              AND v_card.pos IN ('verb','noun','adjective','adverb') AND v_card.pos <> v_src_pos
              -- C-1114-07 (decided 14.11): for an EXPRESSION source the guessed part of speech only removes cards of
              -- another part of speech of a word that HAS a card of that part of speech (skje noun when skje verb
              -- exists); otherwise the pair goes to the meaning check (translations, definitions, substitution)
              AND (c.source_entity_type <> 'expression' OR EXISTS (
                SELECT 1 FROM jsonb_array_elements(c.target_entity_ids) t2
                JOIN public.lexemes l2 ON l2.id = (t2->>'id')::uuid
                WHERE t2->>'entity_type' = 'lexeme' AND l2.pos = v_src_pos
                  AND coalesce(l2.dictionary_status, 'active') <> 'excluded')) THEN
          v_status := 'rejected_rule'; v_reason := 'incompatible_part_of_speech';
        ELSIF coalesce(btrim(c.naob_gloss), '') = '' THEN
          v_status := 'needs_manual_review'; v_reason := 'no_source_gloss';
        ELSIF v_status = 'queued' AND coalesce(array_length(v_defs, 1), 0) = 0 THEN
          v_status := 'needs_manual_review'; v_reason := 'target_without_definition';
        END IF;
        v_pairs := v_pairs || jsonb_build_object('etype', v_card.etype, 'eid', v_card.eid,
          'key', coalesce(v_art::text, 'none'), 'status', v_status, 'reason', v_reason,
          'target', jsonb_build_object('entity_type', v_card.etype, 'entity_id', v_card.eid, 'lemma', v_card.lemma,
            'homograph_key', v_card.hk, 'part_of_speech', v_card.pos, 'article_id', v_art,
            'pos_basis', CASE WHEN v_card.etype = 'expression' THEN 'first_word' ELSE 'card' END,
            'definitions_nb', to_jsonb(coalesce(v_defs, '{}'::text[])),
            'definition_source', CASE WHEN v_art IS NULL THEN 'Lexin' ELSE 'Ordbokene' END,
            'translations', v_tr, 'examples_nb', public.d10_synonym_examples_v1(v_card.etype,v_card.eid)));
      END LOOP;
    END LOOP;
  END LOOP;

  -- more than 5 possible target senses after the rules -> manual review
  SELECT count(*) INTO v_open FROM jsonb_array_elements(v_pairs) p WHERE p->>'status' IN ('queued','waiting_article_cache');
  IF v_open > 5 THEN
    SELECT coalesce(jsonb_agg(CASE WHEN p->>'status' IN ('queued','waiting_article_cache')
      THEN p || jsonb_build_object('status', 'needs_manual_review', 'reason', 'too_many_target_senses') ELSE p END), '[]'::jsonb)
    INTO v_pairs FROM jsonb_array_elements(v_pairs) p;
  END IF;

  IF p_dry_run THEN
    RETURN jsonb_build_object('ok', true, 'dry_run', true, 'candidate_id', c.id, 'source', v_src, 'pairs', v_pairs);
  END IF;

  FOR v_pair IN SELECT p FROM jsonb_array_elements(v_pairs) p LOOP
    v_sense := NULL;
    IF v_pair->>'key' <> 'none' AND jsonb_array_length(v_pair->'target'->'definitions_nb') > 0 THEN
      INSERT INTO public.semantic_senses AS s (entity_type, entity_id, semantic_pos, source, source_article_id,
        source_sense_key, definition, definition_hash, evidence)
      VALUES (v_pair->>'etype', (v_pair->>'eid')::uuid, v_pair->'target'->>'part_of_speech', 'Ordbokene',
        v_pair->>'key', (v_pair->>'etype') || ':' || (v_pair->>'eid'),
        array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_pair->'target'->'definitions_nb')), ' | '),
        md5((v_pair->'target'->'definitions_nb')::text), jsonb_build_object('by', 'd10_synonym_prepare_candidate_v1'))
      ON CONFLICT (source, source_article_id, source_sense_key) DO UPDATE SET
        definition = EXCLUDED.definition, definition_hash = EXCLUDED.definition_hash,
        semantic_pos = EXCLUDED.semantic_pos, updated_at = now()
      RETURNING s.id INTO v_sense;
    END IF;
    v_snapshot := jsonb_build_object('source', v_src, 'target', v_pair->'target',
      'verification_contract',public.d10_synonym_verifier_version_v1() || ':rules-v4',
      'candidate', jsonb_build_object('candidate_id', c.id, 'gloss_id', c.gloss_id, 'naob_gloss', c.naob_gloss,
        'target_text', c.target_text, 'source_job_id', c.source_job_id, 'child_job_id', c.child_job_id,
        'pipeline_version', c.pipeline_version));
    v_hash := public.d10_synonym_pair_content_key_v1(v_snapshot,(v_pair->>'eid')::uuid,v_pair->>'key');
    v_key := (v_pair->>'etype') || ':' || (v_pair->>'eid') || ':' || (v_pair->>'key');
    v_keys := v_keys || v_key;
    INSERT INTO public.synonym_pair_v1 AS p (candidate_id, source_entity_type, source_entity_id, source_sense_id,
      target_entity_type, target_entity_id, target_article_key, target_sense_id, status, rule_reason, snapshot, snapshot_hash)
    VALUES (c.id, c.source_entity_type, c.source_entity_id, v_src_sense, v_pair->>'etype', (v_pair->>'eid')::uuid,
      v_pair->>'key', v_sense, v_pair->>'status', v_pair->>'reason', v_snapshot, v_hash)
    ON CONFLICT (candidate_id, target_entity_type, target_entity_id, target_article_key) DO UPDATE SET
      -- a changed snapshot resets the result; the old one goes to the history
      history = CASE WHEN p.decision IS NOT NULL OR p.status IN ('done','failed') THEN p.history || jsonb_build_array(
        jsonb_build_object('snapshot_hash', p.snapshot_hash, 'snapshot_version', p.snapshot_version, 'status', p.status,
          'decision', p.decision, 'confidence', p.confidence, 'verified_at', p.verified_at, 'published', p.published,
          'snapshot',p.snapshot,'verification_evidence',p.verification_evidence,'verifier_version',p.verifier_version,
          'superseded_at', now())) ELSE p.history END,
      snapshot = EXCLUDED.snapshot, snapshot_hash = EXCLUDED.snapshot_hash,
      snapshot_version = p.snapshot_version + 1, status = EXCLUDED.status, rule_reason = EXCLUDED.rule_reason,
      source_sense_id = EXCLUDED.source_sense_id, target_sense_id = EXCLUDED.target_sense_id,
      decision = NULL, confidence = NULL, verification_evidence = '{}'::jsonb, verifier_version = NULL,
      verified_at = NULL, published = false, attempts = 0, next_attempt_at = NULL, last_error = NULL,
      lease_token = NULL, lease_until = NULL, updated_at = now()
    WHERE p.snapshot_hash IS DISTINCT FROM EXCLUDED.snapshot_hash OR p.status = 'superseded' OR p.force_recheck;
    IF FOUND THEN v_written := v_written + 1; END IF;
  END LOOP;

  -- pairs that are no longer possible (card excluded, article gone)
  UPDATE public.synonym_pair_v1 p SET status = 'superseded', published = false, updated_at = now(),
    history = p.history || jsonb_build_array(jsonb_build_object('superseded_at', now(), 'reason', 'pair_no_longer_possible',
      'decision', p.decision, 'snapshot_hash', p.snapshot_hash))
  WHERE p.candidate_id = c.id AND p.status <> 'superseded'
    AND NOT ((p.target_entity_type || ':' || p.target_entity_id::text || ':' || p.target_article_key) = ANY (v_keys));
  GET DIAGNOSTICS v_reset = ROW_COUNT;

  -- candidate status from its pairs (superseded pairs do not count):
  --   a pair to verify -> verification_queued; one for manual review ->
  --   needs_manual_review; NO target card at all (the child job made none,
  --   e.g. feste) -> needs_manual_review 'no_target_card'; only rule
  --   rejections -> rejected
  -- D10 28.10.2026 (agreed, variant B): an expression without a card whose
  -- Ordbøkene check in the child job really ran (done) and found no own
  -- article is an explanation from NAOB, not a lexical unit: rejected
  -- 'naob_explanation' (out of the problem words). A check that failed
  -- (technical) keeps 'no_target_card' (stays in the list for a re-run).
  v_explanation := c.target_kind = 'expression' AND c.child_job_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.lexeme_processing_items i
    JOIN public.lexeme_source_checks s ON s.item_id = i.id AND s.source = 'Ordbokene'
    WHERE i.job_id = c.child_job_id AND i.match_type = 'expression'
      AND lower(btrim(i.normalized_lemma)) = lower(btrim(c.target_text))
      AND s.status = 'done' AND coalesce(s.whole_unit_match, false) = false);
  UPDATE public.synonym_candidate_queue q SET stage1_status = s.new_status,
    verification_evidence = q.verification_evidence || jsonb_build_object('stage_a',
      jsonb_build_object('reason', s.reason, 'prepared_at', now())),
    updated_at = now()
  FROM (
    SELECT CASE
        WHEN bool_or(p.status IN ('queued','waiting_article_cache','processing','retry_wait')) THEN 'verification_queued'
        WHEN bool_or(p.status = 'needs_manual_review') THEN 'needs_manual_review'
        WHEN count(p.id) = 0 AND v_explanation THEN 'rejected'
        WHEN count(p.id) = 0 THEN 'needs_manual_review'
        WHEN bool_and(p.status = 'rejected_rule') THEN 'rejected'
        ELSE NULL END AS new_status,
      CASE WHEN count(p.id) = 0 AND v_explanation THEN 'naob_explanation'
        WHEN count(p.id) = 0 THEN 'no_target_card'
        WHEN bool_and(p.status = 'rejected_rule') THEN string_agg(DISTINCT p.rule_reason, ',')
        ELSE NULL END AS reason
    FROM public.synonym_pair_v1 p
    WHERE p.candidate_id = c.id AND p.status <> 'superseded'
  ) s
  WHERE q.id = c.id AND s.new_status IS NOT NULL
    AND q.stage1_status IN ('candidate','waiting_enrichment','verification_queued','needs_manual_review','rejected');

  RETURN jsonb_build_object('ok', true, 'candidate_id', c.id, 'pairs', jsonb_array_length(v_pairs),
    'written', v_written, 'superseded', v_reset);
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
-- p_release = true (time limit): the owned candidates go back to the old path (child jobs), nothing is lost.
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
    -- an expression the resolver already found: as d10_expr_resolver_record_v1 would have done for a free candidate
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'pending', stage1_status = 'candidate',
      verification_evidence = (c.verification_evidence - 'stage_a') || jsonb_build_object('expression_resolver',
        jsonb_build_object('status', 'resolved', 'at', now(), 'expression_id', x.expression_id)),
      updated_at = now()
    FROM public.synonym_expression_resolution_v1 x
    WHERE c.verification_evidence->>'stage2_job' = v_marker AND c.dispatch_status = 'awaiting_parent'
      AND c.target_kind = 'expression' AND x.norm_text = lower(btrim(c.target_text))
      AND x.status = 'resolved' AND x.expression_id IS NOT NULL;
    UPDATE public.synonym_candidate_queue c SET
      verification_evidence = (c.verification_evidence - 'stage2_job')
        || jsonb_build_object('stage2_released', p_job_id, 'stage2_released_at', now()),
      updated_at = now()
    WHERE c.verification_evidence->>'stage2_job' = v_marker;
    GET DIAGNOSTICS v_released = ROW_COUNT;
    -- a head word that was waiting in this job: the expression is looked up again on the normal path
    UPDATE public.synonym_expression_resolution_v1 x SET parent_job_id = NULL, updated_at = now()
    WHERE x.status = 'parent_waiting' AND x.parent_job_id = p_job_id;
    RETURN jsonb_build_object('ok', true, 'released', v_released);
  END IF;

  FOR r IN
    SELECT DISTINCT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind,
           x.status, x.expression_id, x.word_pos, x.parent_lemma, x.parent_pos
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
REVOKE ALL ON FUNCTION public.d10_job_stage2_pull_v1(uuid, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_job_stage2_add_item_v1(uuid, text, text, uuid, uuid, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_resolution_owned_v1(text, text) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_job_stage2_pull_v1(uuid, boolean) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_job_stage2_add_item_v1(uuid, text, text, uuid, uuid, text, text) FROM anon, authenticated';
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_resolution_owned_v1(text, text) FROM anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_job_stage2_pull_v1(uuid, boolean) TO service_role';
  END IF;
END $$;

-- C-1114-07: pairs of expression sources rejected by the part-of-speech rule are prepared again with the new rule
-- (the refresh queue decides; nothing is deleted)
DO $$
DECLARE v_id uuid;
BEGIN
  IF to_regprocedure('public.d10_synonym_enqueue_refresh_v1(uuid,uuid,text,boolean)') IS NULL THEN RETURN; END IF;
  FOR v_id IN
    SELECT DISTINCT c.id FROM public.synonym_pair_v1 p
    JOIN public.synonym_candidate_queue c ON c.id = p.candidate_id
    WHERE p.status = 'rejected_rule' AND p.rule_reason = 'incompatible_part_of_speech'
      AND c.source_entity_type = 'expression' AND c.source_active
  LOOP
    PERFORM public.d10_synonym_enqueue_refresh_v1(v_id, NULL, 'pos_rule_expression_v1');
  END LOOP;
END $$;
