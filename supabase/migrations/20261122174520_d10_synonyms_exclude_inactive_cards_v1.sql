SET lock_timeout='5s'; SET statement_timeout='10s';
DO $guard$ DECLARE d text; BEGIN SELECT replace(pg_get_functiondef(p.oid),chr(13),'') INTO STRICT d FROM pg_proc p WHERE p.pronamespace='public'::regnamespace AND p.proname='d10_job_stage2_synonyms_v1'; IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_job_stage2_synonyms_v1(p_job_id uuid)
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
    -- C-1122-11: parked synonyms require an explicit manual run, never automatic unparking.
    FOR r IN
      SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind,
             array_agg(DISTINCT c.expected_pos) FILTER (WHERE c.expected_pos IS NOT NULL) AS poss,
             bool_or(c.expected_pos IS NULL) AS any_free
      FROM public.synonym_candidate_queue c
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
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
          SELECT x.status INTO v_resolution FROM public.synonym_expression_resolution_v1 x WHERE x.norm_text=r.norm;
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
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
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
        WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.dictionary_status,'active')='active' AND coalesce(l.homograph_key, '') = ''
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
          UPDATE public.synonym_candidate_queue c SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now(),
            verification_evidence = c.verification_evidence || jsonb_build_object('stage2_job', p_job_id)
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'lexeme';
          v_resolver := v_resolver + 1;
          CONTINUE;
        ELSE
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.dictionary_status,'active')='active' AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (r.any_free OR coalesce(cardinality(r.poss), 0) = 0 OR l.pos = ANY (r.poss)
                 OR NOT EXISTS (SELECT 1 FROM public.lexemes l2
                   WHERE lower(btrim(l2.lemma)) = r.norm AND coalesce(l2.dictionary_status,'active')='active' AND coalesce(l2.homograph_key, '') = ''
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
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
        AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
        AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = r.kind;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_cands := v_cands + v_n;
      v_targets := v_targets + 1;
    END LOOP;
  END IF;

  PERFORM public.d10_job_stage2_pull_v1(p_job_id,true);
  v_result := jsonb_build_object('collected_naob', v_collected, 'bm', v_bm,
    'pipeline_enabled', v_cfg.pipeline_enabled, 'targets', v_targets, 'candidates', v_cands,
    'items_added', v_items, 'already_in_job', v_existing, 'to_resolver', 0, 'deferred_to_manual', v_resolver, 'membership_frozen', true);
  UPDATE public.lexeme_processing_jobs j SET
    total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
    summary = coalesce(j.summary, '{}'::jsonb) || jsonb_build_object('stage2_synonyms_at', now(),
      'stage2_synonyms', v_result),
    updated_at = now()
  WHERE j.id = p_job_id;
  RETURN jsonb_build_object('ok', true) || v_result;
END
$function$
$new$,chr(13),'') THEN RETURN; END IF; IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_job_stage2_synonyms_v1(p_job_id uuid)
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
    -- C-1122-11: parked synonyms require an explicit manual run, never automatic unparking.
    FOR r IN
      SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind,
             array_agg(DISTINCT c.expected_pos) FILTER (WHERE c.expected_pos IS NOT NULL) AS poss,
             bool_or(c.expected_pos IS NULL) AS any_free
      FROM public.synonym_candidate_queue c
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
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
          SELECT x.status INTO v_resolution FROM public.synonym_expression_resolution_v1 x WHERE x.norm_text=r.norm;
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
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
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
          UPDATE public.synonym_candidate_queue c SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now(),
            verification_evidence = c.verification_evidence || jsonb_build_object('stage2_job', p_job_id)
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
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
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
        AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
        AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = r.kind;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_cands := v_cands + v_n;
      v_targets := v_targets + 1;
    END LOOP;
  END IF;

  PERFORM public.d10_job_stage2_pull_v1(p_job_id,true);
  v_result := jsonb_build_object('collected_naob', v_collected, 'bm', v_bm,
    'pipeline_enabled', v_cfg.pipeline_enabled, 'targets', v_targets, 'candidates', v_cands,
    'items_added', v_items, 'already_in_job', v_existing, 'to_resolver', 0, 'deferred_to_manual', v_resolver, 'membership_frozen', true);
  UPDATE public.lexeme_processing_jobs j SET
    total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
    summary = coalesce(j.summary, '{}'::jsonb) || jsonb_build_object('stage2_synonyms_at', now(),
      'stage2_synonyms', v_result),
    updated_at = now()
  WHERE j.id = p_job_id;
  RETURN jsonb_build_object('ok', true) || v_result;
END
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112216_FUNCTION_CHANGED'; END IF; INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('C112216:function:d10_job_stage2_synonyms_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING; EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_job_stage2_synonyms_v1(p_job_id uuid)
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
    -- C-1122-11: parked synonyms require an explicit manual run, never automatic unparking.
    FOR r IN
      SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind,
             array_agg(DISTINCT c.expected_pos) FILTER (WHERE c.expected_pos IS NOT NULL) AS poss,
             bool_or(c.expected_pos IS NULL) AS any_free
      FROM public.synonym_candidate_queue c
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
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
          SELECT x.status INTO v_resolution FROM public.synonym_expression_resolution_v1 x WHERE x.norm_text=r.norm;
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
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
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
        WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.dictionary_status,'active')='active' AND coalesce(l.homograph_key, '') = ''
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
          UPDATE public.synonym_candidate_queue c SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now(),
            verification_evidence = c.verification_evidence || jsonb_build_object('stage2_job', p_job_id)
          WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
            AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
            AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = 'lexeme';
          v_resolver := v_resolver + 1;
          CONTINUE;
        ELSE
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = r.norm AND coalesce(l.dictionary_status,'active')='active' AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (r.any_free OR coalesce(cardinality(r.poss), 0) = 0 OR l.pos = ANY (r.poss)
                 OR NOT EXISTS (SELECT 1 FROM public.lexemes l2
                   WHERE lower(btrim(l2.lemma)) = r.norm AND coalesce(l2.dictionary_status,'active')='active' AND coalesce(l2.homograph_key, '') = ''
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
        AND NOT (coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')
        AND c.pipeline_version = v_cfg.pipeline_version AND c.dispatch_status = ANY (v_statuses)
        AND lower(btrim(c.target_text)) = r.norm AND c.target_kind = r.kind;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      v_cands := v_cands + v_n;
      v_targets := v_targets + 1;
    END LOOP;
  END IF;

  PERFORM public.d10_job_stage2_pull_v1(p_job_id,true);
  v_result := jsonb_build_object('collected_naob', v_collected, 'bm', v_bm,
    'pipeline_enabled', v_cfg.pipeline_enabled, 'targets', v_targets, 'candidates', v_cands,
    'items_added', v_items, 'already_in_job', v_existing, 'to_resolver', 0, 'deferred_to_manual', v_resolver, 'membership_frozen', true);
  UPDATE public.lexeme_processing_jobs j SET
    total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
    summary = coalesce(j.summary, '{}'::jsonb) || jsonb_build_object('stage2_synonyms_at', now(),
      'stage2_synonyms', v_result),
    updated_at = now()
  WHERE j.id = p_job_id;
  RETURN jsonb_build_object('ok', true) || v_result;
END
$function$
$new$; END $guard$;
DO $guard$ DECLARE d text; BEGIN SELECT replace(pg_get_functiondef(p.oid),chr(13),'') INTO STRICT d FROM pg_proc p WHERE p.pronamespace='public'::regnamespace AND p.proname='d10_synonym_dispatch_v1'; IF d=replace($new$CREATE OR REPLACE FUNCTION public.d10_synonym_dispatch_v1(p_exclude_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cfg public.synonym_pipeline_config%rowtype;
  v_job uuid;
  v_user text;
  v_target record;
  v_card record;
  v_item uuid;
  v_items integer := 0;
  v_targets integer := 0;
  v_ready integer := 0;
  v_not integer := 0;
  v_pos integer := 0;
  v_unready integer;
  v_today integer;
  v_in_job integer := 0;
  v_jobs jsonb := '[]'::jsonb;
  v_known integer;
  v_in_catalog boolean := true;
  v_new_expr integer := 0;
  v_resolution text;
  v_force boolean := false;
  v_active integer := 0;
  v_accepted constant text[] := ARRAY['multi_source','usage_verified','authoritative','verified',
    'source_verified','multi_source_verified'];
BEGIN
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  IF NOT v_cfg.pipeline_enabled THEN RETURN jsonb_build_object('ok', true, 'dispatched', false, 'reason', 'pipeline_disabled'); END IF;
  PERFORM pg_advisory_xact_lock(20261027, 2);

  -- agreed 27.10.2026: no wait for another active child job. A target that
  -- already waits in an active child job is joined to it (no second item for
  -- the same word). dispatcher_batch_size targets per child job; the daily
  -- limit is checked before each new child job.
  SELECT count(*) INTO v_today FROM public.lexeme_processing_jobs j
  WHERE j.input_type = 'synonym_candidate' AND j.created_at > now() - interval '24 hours';
  -- D10_synonym_concurrency_v1 (02.11.2026, agreed): max_concurrent_jobs is applied. Child jobs still running
  -- (not finished, not the job that is just ending, started in the last 6 h so a lost job cannot block forever)
  -- count; a new child job is opened only while fewer than max_concurrent_jobs run. Targets that do not fit stay
  -- 'pending' and are dispatched by a later call (maintenance tick, end of a child job).
  -- D10_synonym_active_by_stage_v1 (12.11.2026): "still running" = the supervisor has not finished the job. The item
  -- recalculation sets status 'done' and finished_at as soon as all items are done, while the supervisor still runs
  -- the enrichment chains - such a job was not counted and a second child job was opened (804908df + d5f060c0).
  SELECT count(*) INTO v_active FROM public.lexeme_processing_jobs j
  LEFT JOIN public.pipeline_supervisor_state s ON s.job_id = j.id
  WHERE j.input_type = 'synonym_candidate'
    AND coalesce(j.status, '') NOT IN ('completed', 'needs_manual_review', 'failed', 'cancelled')
    AND coalesce(s.stage, '') NOT IN ('done', 'needs_manual_review')
    AND j.id IS DISTINCT FROM p_exclude_job_id AND j.created_at > now() - interval '6 hours';

  FOR v_target IN
    SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind, min(c.created_at) AS first_at
    FROM public.synonym_candidate_queue c
    WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
      AND c.pipeline_version = v_cfg.pipeline_version AND c.target_kind IS NOT NULL
    GROUP BY 1, 2
    ORDER BY 3, 1
  LOOP
    -- the same target already waits in an active child job: join it
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job',
      child_job_id = o.child_job_id, dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      verification_evidence = CASE WHEN c.verification_evidence ? 'force_dispatch_job'
        THEN (c.verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', o.child_job_id)
        ELSE c.verification_evidence END
    FROM (SELECT c2.child_job_id FROM public.synonym_candidate_queue c2
          JOIN public.lexeme_processing_jobs j2 ON j2.id = c2.child_job_id
          LEFT JOIN public.pipeline_supervisor_state s2 ON s2.job_id = j2.id
          WHERE c2.dispatch_status = 'in_child_job' AND lower(btrim(c2.target_text)) = v_target.norm
            AND c2.child_job_id IS DISTINCT FROM p_exclude_job_id  -- the job that is just ending
            AND c2.target_kind = v_target.kind
            AND (s2.stage IS NULL OR s2.stage NOT IN ('done','needs_manual_review'))
          ORDER BY c2.dispatched_at LIMIT 1) o
    WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
      AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind;
    IF FOUND THEN CONTINUE; END IF;

    -- D10_synonym_force_dispatch_v1: a target sent again by a text analysis is processed even when it is ready
    v_force := EXISTS (SELECT 1 FROM public.synonym_candidate_queue c
      WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
        AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind
        AND c.verification_evidence ? 'force_dispatch_job');

    IF v_target.kind = 'expression' THEN
      SELECT x.id, x.normalized_key, x.verification_status INTO v_card
      FROM public.expression_catalog x WHERE x.normalized_key = v_target.norm
      ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
      v_in_catalog := FOUND;
      IF NOT v_in_catalog THEN
        -- D10 29.10.2026 (agreed, variant A): an expression that is not in the
        -- catalog first goes to the expression resolver (synonym-verifier):
        -- Ordbøkene phrase search -> its own article -> the head word article
        -- (referers) -> the expressions of that article are extracted by the
        -- existing ordbokene chain -> the expression comes back here as a
        -- catalog entry. Not found in Ordbøkene -> NAOB explanation.
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status)
        VALUES (v_target.norm, 'queued')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved')
        RETURNING r.status INTO v_resolution;
        IF v_resolution IS NULL THEN
          SELECT r.status INTO v_resolution FROM public.synonym_expression_resolution_v1 r WHERE r.norm_text = v_target.norm;
        END IF;
        IF v_resolution = 'explanation' THEN
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'not_dispatchable', stage1_status = 'rejected',
            verification_evidence = verification_evidence || jsonb_build_object('stage_a',
              jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver')),
            updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        ELSE
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        END IF;
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      ELSIF coalesce(v_card.verification_status, '') = ANY (v_accepted) AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'expression'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
    ELSE
      -- a word: main cards with a known part of speech; ready when none of
      -- them needs work (active + accepted verification)
      SELECT count(*) FILTER (WHERE NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted))),
             count(*)
        INTO v_unready, v_known
      FROM public.lexemes l
      WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.dictionary_status,'active')='active' AND coalesce(l.homograph_key, '') = ''
        AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown');
      IF v_known > 0 AND v_unready = 0 AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'lexeme'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
      IF v_known = 0 THEN
        -- D10 29.10.2026 (agreed): a word that has no card yet first goes to the
        -- resolver, which reads its Ordbøkene articles: one item per part of
        -- speech found (was: one item without part of speech -> the gate stopped
        -- it with unknown_pos_requires_review: feste, overstå, rangle).
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status, kind)
        VALUES (v_target.norm, 'queued', 'word')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', kind = 'word', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved');
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
          stage1_status = 'awaiting_target_resolution', updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      END IF;
    END IF;

    -- a full child job is closed; the next target opens a new one
    IF v_job IS NOT NULL AND v_in_job >= v_cfg.dispatcher_batch_size THEN
      PERFORM public.d10_synonym_close_child_job_v1(v_job);
      v_jobs := v_jobs || to_jsonb(v_job);
      v_job := NULL;
      v_in_job := 0;
    END IF;
    -- the child job is created with the first target that needs work
    IF v_job IS NULL THEN
      EXIT WHEN v_today >= v_cfg.daily_job_limit;
      EXIT WHEN v_active >= v_cfg.max_concurrent_jobs;
      v_today := v_today + 1;
      v_active := v_active + 1;
      SELECT j.user_id INTO v_user FROM public.synonym_candidate_queue c
      JOIN public.lexeme_processing_jobs j ON j.id = c.source_job_id
      WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND lower(btrim(c.target_text)) = v_target.norm
      ORDER BY c.created_at LIMIT 1;
      INSERT INTO public.lexeme_processing_jobs (user_id, input_type, input_text, status,
        total_items, done_items, partial_items, failed_items, skipped_items, summary, created_at, updated_at)
      VALUES (v_user, 'synonym_candidate', '', 'pending', 0, 0, 0, 0, 0,
        jsonb_build_object('created_by', 'd10_synonym_dispatch_v1', 'origin_type', 'synonym_candidate',
          'origin_depth', 1, 'pipeline_version', v_cfg.pipeline_version,
          'ingestion_version', 'd10_synonym_child_job_v1'), now(), now())
      RETURNING id INTO v_job;
    END IF;

    IF v_target.kind = 'expression' THEN
      INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
        normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
      VALUES (v_job, CASE WHEN v_in_catalog THEN v_card.id END, NULL, v_target.norm, v_target.norm,
        CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END, v_target.norm,
        'expression', 'expression', 'pending', 'source_checks', 0, 3,
        jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
          'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
          'expression_in_catalog', v_in_catalog))
      RETURNING id INTO v_item;
      INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
        query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
      SELECT v_job, v_item, NULL, s, 'lemma', CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END,
        v_target.norm, 'expression', 'pending', 0, 3,
        '{}'::jsonb, '[]'::jsonb, 1
      FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
      v_items := v_items + 1; v_pos := v_pos + 1;
    ELSE
      -- like analyze-text for a single word: one item per known part of
      -- speech that still needs work (not the first homonym!), or one item
      -- without part of speech for a word that is not in the database yet
      IF v_known > 0 THEN
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.dictionary_status,'active')='active' AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (v_force OR NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted)))
          ORDER BY l.pos, l.id
        LOOP
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, lower(btrim(v_card.lemma)), v_target.norm,
            v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
              'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
              'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
          RETURNING id INTO v_item;
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT v_job, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), v_target.norm, 'token', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END LOOP;
      ELSE
        INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
          normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
        VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, v_target.norm, v_target.norm,
          NULL, 'token', 'pending', 'source_checks', 0, 3,
          jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
            'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1))
        RETURNING id INTO v_item;
        INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
          query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
        SELECT v_job, v_item, NULL, s, 'lemma', v_target.norm, v_target.norm, 'token', 'pending', 0, 3,
          '{}'::jsonb, '[]'::jsonb, 1
        FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
        v_items := v_items + 1;
      END IF;
      v_pos := v_pos + 1;
    END IF;

    UPDATE public.synonym_candidate_queue SET dispatch_status = 'in_child_job', child_job_id = v_job,
      dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      -- D10_synonym_force_dispatch_v1: the force mark is used once
      verification_evidence = CASE WHEN verification_evidence ? 'force_dispatch_job'
        THEN (verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', v_job)
        ELSE verification_evidence END
    WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
      AND lower(btrim(target_text)) = v_target.norm AND target_kind = v_target.kind;
    v_targets := v_targets + 1;
    v_in_job := v_in_job + 1;
  END LOOP;

  IF v_job IS NOT NULL THEN
    PERFORM public.d10_synonym_close_child_job_v1(v_job);
    v_jobs := v_jobs || to_jsonb(v_job);
  END IF;
  RETURN jsonb_build_object('ok', true, 'dispatched', jsonb_array_length(v_jobs) > 0, 'child_job_ids', v_jobs,
    'targets', v_targets, 'items', v_items, 'skipped_ready', v_ready, 'not_dispatchable', v_not, 'new_expressions', v_new_expr,
    'daily_limit_reached', v_today >= v_cfg.daily_job_limit,
    'active_child_jobs', v_active, 'max_concurrent_jobs', v_cfg.max_concurrent_jobs);
END
$function$
$new$,chr(13),'') THEN RETURN; END IF; IF d IS DISTINCT FROM replace($old$CREATE OR REPLACE FUNCTION public.d10_synonym_dispatch_v1(p_exclude_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cfg public.synonym_pipeline_config%rowtype;
  v_job uuid;
  v_user text;
  v_target record;
  v_card record;
  v_item uuid;
  v_items integer := 0;
  v_targets integer := 0;
  v_ready integer := 0;
  v_not integer := 0;
  v_pos integer := 0;
  v_unready integer;
  v_today integer;
  v_in_job integer := 0;
  v_jobs jsonb := '[]'::jsonb;
  v_known integer;
  v_in_catalog boolean := true;
  v_new_expr integer := 0;
  v_resolution text;
  v_force boolean := false;
  v_active integer := 0;
  v_accepted constant text[] := ARRAY['multi_source','usage_verified','authoritative','verified',
    'source_verified','multi_source_verified'];
BEGIN
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  IF NOT v_cfg.pipeline_enabled THEN RETURN jsonb_build_object('ok', true, 'dispatched', false, 'reason', 'pipeline_disabled'); END IF;
  PERFORM pg_advisory_xact_lock(20261027, 2);

  -- agreed 27.10.2026: no wait for another active child job. A target that
  -- already waits in an active child job is joined to it (no second item for
  -- the same word). dispatcher_batch_size targets per child job; the daily
  -- limit is checked before each new child job.
  SELECT count(*) INTO v_today FROM public.lexeme_processing_jobs j
  WHERE j.input_type = 'synonym_candidate' AND j.created_at > now() - interval '24 hours';
  -- D10_synonym_concurrency_v1 (02.11.2026, agreed): max_concurrent_jobs is applied. Child jobs still running
  -- (not finished, not the job that is just ending, started in the last 6 h so a lost job cannot block forever)
  -- count; a new child job is opened only while fewer than max_concurrent_jobs run. Targets that do not fit stay
  -- 'pending' and are dispatched by a later call (maintenance tick, end of a child job).
  -- D10_synonym_active_by_stage_v1 (12.11.2026): "still running" = the supervisor has not finished the job. The item
  -- recalculation sets status 'done' and finished_at as soon as all items are done, while the supervisor still runs
  -- the enrichment chains - such a job was not counted and a second child job was opened (804908df + d5f060c0).
  SELECT count(*) INTO v_active FROM public.lexeme_processing_jobs j
  LEFT JOIN public.pipeline_supervisor_state s ON s.job_id = j.id
  WHERE j.input_type = 'synonym_candidate'
    AND coalesce(j.status, '') NOT IN ('completed', 'needs_manual_review', 'failed', 'cancelled')
    AND coalesce(s.stage, '') NOT IN ('done', 'needs_manual_review')
    AND j.id IS DISTINCT FROM p_exclude_job_id AND j.created_at > now() - interval '6 hours';

  FOR v_target IN
    SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind, min(c.created_at) AS first_at
    FROM public.synonym_candidate_queue c
    WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
      AND c.pipeline_version = v_cfg.pipeline_version AND c.target_kind IS NOT NULL
    GROUP BY 1, 2
    ORDER BY 3, 1
  LOOP
    -- the same target already waits in an active child job: join it
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job',
      child_job_id = o.child_job_id, dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      verification_evidence = CASE WHEN c.verification_evidence ? 'force_dispatch_job'
        THEN (c.verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', o.child_job_id)
        ELSE c.verification_evidence END
    FROM (SELECT c2.child_job_id FROM public.synonym_candidate_queue c2
          JOIN public.lexeme_processing_jobs j2 ON j2.id = c2.child_job_id
          LEFT JOIN public.pipeline_supervisor_state s2 ON s2.job_id = j2.id
          WHERE c2.dispatch_status = 'in_child_job' AND lower(btrim(c2.target_text)) = v_target.norm
            AND c2.child_job_id IS DISTINCT FROM p_exclude_job_id  -- the job that is just ending
            AND c2.target_kind = v_target.kind
            AND (s2.stage IS NULL OR s2.stage NOT IN ('done','needs_manual_review'))
          ORDER BY c2.dispatched_at LIMIT 1) o
    WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
      AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind;
    IF FOUND THEN CONTINUE; END IF;

    -- D10_synonym_force_dispatch_v1: a target sent again by a text analysis is processed even when it is ready
    v_force := EXISTS (SELECT 1 FROM public.synonym_candidate_queue c
      WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
        AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind
        AND c.verification_evidence ? 'force_dispatch_job');

    IF v_target.kind = 'expression' THEN
      SELECT x.id, x.normalized_key, x.verification_status INTO v_card
      FROM public.expression_catalog x WHERE x.normalized_key = v_target.norm
      ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
      v_in_catalog := FOUND;
      IF NOT v_in_catalog THEN
        -- D10 29.10.2026 (agreed, variant A): an expression that is not in the
        -- catalog first goes to the expression resolver (synonym-verifier):
        -- Ordbøkene phrase search -> its own article -> the head word article
        -- (referers) -> the expressions of that article are extracted by the
        -- existing ordbokene chain -> the expression comes back here as a
        -- catalog entry. Not found in Ordbøkene -> NAOB explanation.
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status)
        VALUES (v_target.norm, 'queued')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved')
        RETURNING r.status INTO v_resolution;
        IF v_resolution IS NULL THEN
          SELECT r.status INTO v_resolution FROM public.synonym_expression_resolution_v1 r WHERE r.norm_text = v_target.norm;
        END IF;
        IF v_resolution = 'explanation' THEN
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'not_dispatchable', stage1_status = 'rejected',
            verification_evidence = verification_evidence || jsonb_build_object('stage_a',
              jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver')),
            updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        ELSE
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        END IF;
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      ELSIF coalesce(v_card.verification_status, '') = ANY (v_accepted) AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'expression'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
    ELSE
      -- a word: main cards with a known part of speech; ready when none of
      -- them needs work (active + accepted verification)
      SELECT count(*) FILTER (WHERE NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted))),
             count(*)
        INTO v_unready, v_known
      FROM public.lexemes l
      WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.homograph_key, '') = ''
        AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown');
      IF v_known > 0 AND v_unready = 0 AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'lexeme'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
      IF v_known = 0 THEN
        -- D10 29.10.2026 (agreed): a word that has no card yet first goes to the
        -- resolver, which reads its Ordbøkene articles: one item per part of
        -- speech found (was: one item without part of speech -> the gate stopped
        -- it with unknown_pos_requires_review: feste, overstå, rangle).
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status, kind)
        VALUES (v_target.norm, 'queued', 'word')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', kind = 'word', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved');
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
          stage1_status = 'awaiting_target_resolution', updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      END IF;
    END IF;

    -- a full child job is closed; the next target opens a new one
    IF v_job IS NOT NULL AND v_in_job >= v_cfg.dispatcher_batch_size THEN
      PERFORM public.d10_synonym_close_child_job_v1(v_job);
      v_jobs := v_jobs || to_jsonb(v_job);
      v_job := NULL;
      v_in_job := 0;
    END IF;
    -- the child job is created with the first target that needs work
    IF v_job IS NULL THEN
      EXIT WHEN v_today >= v_cfg.daily_job_limit;
      EXIT WHEN v_active >= v_cfg.max_concurrent_jobs;
      v_today := v_today + 1;
      v_active := v_active + 1;
      SELECT j.user_id INTO v_user FROM public.synonym_candidate_queue c
      JOIN public.lexeme_processing_jobs j ON j.id = c.source_job_id
      WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND lower(btrim(c.target_text)) = v_target.norm
      ORDER BY c.created_at LIMIT 1;
      INSERT INTO public.lexeme_processing_jobs (user_id, input_type, input_text, status,
        total_items, done_items, partial_items, failed_items, skipped_items, summary, created_at, updated_at)
      VALUES (v_user, 'synonym_candidate', '', 'pending', 0, 0, 0, 0, 0,
        jsonb_build_object('created_by', 'd10_synonym_dispatch_v1', 'origin_type', 'synonym_candidate',
          'origin_depth', 1, 'pipeline_version', v_cfg.pipeline_version,
          'ingestion_version', 'd10_synonym_child_job_v1'), now(), now())
      RETURNING id INTO v_job;
    END IF;

    IF v_target.kind = 'expression' THEN
      INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
        normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
      VALUES (v_job, CASE WHEN v_in_catalog THEN v_card.id END, NULL, v_target.norm, v_target.norm,
        CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END, v_target.norm,
        'expression', 'expression', 'pending', 'source_checks', 0, 3,
        jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
          'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
          'expression_in_catalog', v_in_catalog))
      RETURNING id INTO v_item;
      INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
        query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
      SELECT v_job, v_item, NULL, s, 'lemma', CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END,
        v_target.norm, 'expression', 'pending', 0, 3,
        '{}'::jsonb, '[]'::jsonb, 1
      FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
      v_items := v_items + 1; v_pos := v_pos + 1;
    ELSE
      -- like analyze-text for a single word: one item per known part of
      -- speech that still needs work (not the first homonym!), or one item
      -- without part of speech for a word that is not in the database yet
      IF v_known > 0 THEN
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (v_force OR NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted)))
          ORDER BY l.pos, l.id
        LOOP
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, lower(btrim(v_card.lemma)), v_target.norm,
            v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
              'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
              'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
          RETURNING id INTO v_item;
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT v_job, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), v_target.norm, 'token', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END LOOP;
      ELSE
        INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
          normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
        VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, v_target.norm, v_target.norm,
          NULL, 'token', 'pending', 'source_checks', 0, 3,
          jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
            'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1))
        RETURNING id INTO v_item;
        INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
          query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
        SELECT v_job, v_item, NULL, s, 'lemma', v_target.norm, v_target.norm, 'token', 'pending', 0, 3,
          '{}'::jsonb, '[]'::jsonb, 1
        FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
        v_items := v_items + 1;
      END IF;
      v_pos := v_pos + 1;
    END IF;

    UPDATE public.synonym_candidate_queue SET dispatch_status = 'in_child_job', child_job_id = v_job,
      dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      -- D10_synonym_force_dispatch_v1: the force mark is used once
      verification_evidence = CASE WHEN verification_evidence ? 'force_dispatch_job'
        THEN (verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', v_job)
        ELSE verification_evidence END
    WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
      AND lower(btrim(target_text)) = v_target.norm AND target_kind = v_target.kind;
    v_targets := v_targets + 1;
    v_in_job := v_in_job + 1;
  END LOOP;

  IF v_job IS NOT NULL THEN
    PERFORM public.d10_synonym_close_child_job_v1(v_job);
    v_jobs := v_jobs || to_jsonb(v_job);
  END IF;
  RETURN jsonb_build_object('ok', true, 'dispatched', jsonb_array_length(v_jobs) > 0, 'child_job_ids', v_jobs,
    'targets', v_targets, 'items', v_items, 'skipped_ready', v_ready, 'not_dispatchable', v_not, 'new_expressions', v_new_expr,
    'daily_limit_reached', v_today >= v_cfg.daily_job_limit,
    'active_child_jobs', v_active, 'max_concurrent_jobs', v_cfg.max_concurrent_jobs);
END
$function$
$old$,chr(13),'') THEN RAISE EXCEPTION 'C112216_FUNCTION_CHANGED'; END IF; INSERT INTO private.d10_stage2_freeze_backup_v1(key,payload) VALUES('C112216:function:d10_synonym_dispatch_v1',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING; EXECUTE $new$CREATE OR REPLACE FUNCTION public.d10_synonym_dispatch_v1(p_exclude_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cfg public.synonym_pipeline_config%rowtype;
  v_job uuid;
  v_user text;
  v_target record;
  v_card record;
  v_item uuid;
  v_items integer := 0;
  v_targets integer := 0;
  v_ready integer := 0;
  v_not integer := 0;
  v_pos integer := 0;
  v_unready integer;
  v_today integer;
  v_in_job integer := 0;
  v_jobs jsonb := '[]'::jsonb;
  v_known integer;
  v_in_catalog boolean := true;
  v_new_expr integer := 0;
  v_resolution text;
  v_force boolean := false;
  v_active integer := 0;
  v_accepted constant text[] := ARRAY['multi_source','usage_verified','authoritative','verified',
    'source_verified','multi_source_verified'];
BEGIN
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  IF NOT v_cfg.pipeline_enabled THEN RETURN jsonb_build_object('ok', true, 'dispatched', false, 'reason', 'pipeline_disabled'); END IF;
  PERFORM pg_advisory_xact_lock(20261027, 2);

  -- agreed 27.10.2026: no wait for another active child job. A target that
  -- already waits in an active child job is joined to it (no second item for
  -- the same word). dispatcher_batch_size targets per child job; the daily
  -- limit is checked before each new child job.
  SELECT count(*) INTO v_today FROM public.lexeme_processing_jobs j
  WHERE j.input_type = 'synonym_candidate' AND j.created_at > now() - interval '24 hours';
  -- D10_synonym_concurrency_v1 (02.11.2026, agreed): max_concurrent_jobs is applied. Child jobs still running
  -- (not finished, not the job that is just ending, started in the last 6 h so a lost job cannot block forever)
  -- count; a new child job is opened only while fewer than max_concurrent_jobs run. Targets that do not fit stay
  -- 'pending' and are dispatched by a later call (maintenance tick, end of a child job).
  -- D10_synonym_active_by_stage_v1 (12.11.2026): "still running" = the supervisor has not finished the job. The item
  -- recalculation sets status 'done' and finished_at as soon as all items are done, while the supervisor still runs
  -- the enrichment chains - such a job was not counted and a second child job was opened (804908df + d5f060c0).
  SELECT count(*) INTO v_active FROM public.lexeme_processing_jobs j
  LEFT JOIN public.pipeline_supervisor_state s ON s.job_id = j.id
  WHERE j.input_type = 'synonym_candidate'
    AND coalesce(j.status, '') NOT IN ('completed', 'needs_manual_review', 'failed', 'cancelled')
    AND coalesce(s.stage, '') NOT IN ('done', 'needs_manual_review')
    AND j.id IS DISTINCT FROM p_exclude_job_id AND j.created_at > now() - interval '6 hours';

  FOR v_target IN
    SELECT lower(btrim(c.target_text)) AS norm, c.target_kind AS kind, min(c.created_at) AS first_at
    FROM public.synonym_candidate_queue c
    WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
      AND c.pipeline_version = v_cfg.pipeline_version AND c.target_kind IS NOT NULL
    GROUP BY 1, 2
    ORDER BY 3, 1
  LOOP
    -- the same target already waits in an active child job: join it
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'in_child_job',
      child_job_id = o.child_job_id, dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      verification_evidence = CASE WHEN c.verification_evidence ? 'force_dispatch_job'
        THEN (c.verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', o.child_job_id)
        ELSE c.verification_evidence END
    FROM (SELECT c2.child_job_id FROM public.synonym_candidate_queue c2
          JOIN public.lexeme_processing_jobs j2 ON j2.id = c2.child_job_id
          LEFT JOIN public.pipeline_supervisor_state s2 ON s2.job_id = j2.id
          WHERE c2.dispatch_status = 'in_child_job' AND lower(btrim(c2.target_text)) = v_target.norm
            AND c2.child_job_id IS DISTINCT FROM p_exclude_job_id  -- the job that is just ending
            AND c2.target_kind = v_target.kind
            AND (s2.stage IS NULL OR s2.stage NOT IN ('done','needs_manual_review'))
          ORDER BY c2.dispatched_at LIMIT 1) o
    WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
      AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind;
    IF FOUND THEN CONTINUE; END IF;

    -- D10_synonym_force_dispatch_v1: a target sent again by a text analysis is processed even when it is ready
    v_force := EXISTS (SELECT 1 FROM public.synonym_candidate_queue c
      WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND c.source_active AND c.origin_depth = 0
        AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind
        AND c.verification_evidence ? 'force_dispatch_job');

    IF v_target.kind = 'expression' THEN
      SELECT x.id, x.normalized_key, x.verification_status INTO v_card
      FROM public.expression_catalog x WHERE x.normalized_key = v_target.norm
      ORDER BY (x.lexeme_id IS NULL), x.id LIMIT 1;
      v_in_catalog := FOUND;
      IF NOT v_in_catalog THEN
        -- D10 29.10.2026 (agreed, variant A): an expression that is not in the
        -- catalog first goes to the expression resolver (synonym-verifier):
        -- Ordbøkene phrase search -> its own article -> the head word article
        -- (referers) -> the expressions of that article are extracted by the
        -- existing ordbokene chain -> the expression comes back here as a
        -- catalog entry. Not found in Ordbøkene -> NAOB explanation.
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status)
        VALUES (v_target.norm, 'queued')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved')
        RETURNING r.status INTO v_resolution;
        IF v_resolution IS NULL THEN
          SELECT r.status INTO v_resolution FROM public.synonym_expression_resolution_v1 r WHERE r.norm_text = v_target.norm;
        END IF;
        IF v_resolution = 'explanation' THEN
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'not_dispatchable', stage1_status = 'rejected',
            verification_evidence = verification_evidence || jsonb_build_object('stage_a',
              jsonb_build_object('reason', 'naob_explanation', 'prepared_at', now(), 'by', 'expression_resolver')),
            updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        ELSE
          UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
            stage1_status = 'awaiting_target_resolution', updated_at = now()
          WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
            AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        END IF;
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      ELSIF coalesce(v_card.verification_status, '') = ANY (v_accepted) AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'expression'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'expression';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
    ELSE
      -- a word: main cards with a known part of speech; ready when none of
      -- them needs work (active + accepted verification)
      SELECT count(*) FILTER (WHERE NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted))),
             count(*)
        INTO v_unready, v_known
      FROM public.lexemes l
      WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.dictionary_status,'active')='active' AND coalesce(l.homograph_key, '') = ''
        AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown');
      IF v_known > 0 AND v_unready = 0 AND NOT v_force THEN
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'skipped_ready',
          stage1_status = 'waiting_enrichment', enrichment_done_at = now(),
          target_entity_ids = public.d10_synonym_target_entities_v1(v_target.norm, 'lexeme'), updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_ready := v_ready + 1; CONTINUE;
      END IF;
      IF v_known = 0 THEN
        -- D10 29.10.2026 (agreed): a word that has no card yet first goes to the
        -- resolver, which reads its Ordbøkene articles: one item per part of
        -- speech found (was: one item without part of speech -> the gate stopped
        -- it with unknown_pos_requires_review: feste, overstå, rangle).
        INSERT INTO public.synonym_expression_resolution_v1 AS r (norm_text, status, kind)
        VALUES (v_target.norm, 'queued', 'word')
        ON CONFLICT (norm_text) DO UPDATE SET status = 'queued', kind = 'word', attempts = 0, rounds = 0,
          next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
        WHERE r.status IN ('failed', 'resolved');
        UPDATE public.synonym_candidate_queue SET dispatch_status = 'awaiting_parent',
          stage1_status = 'awaiting_target_resolution', updated_at = now()
        WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
          AND lower(btrim(target_text)) = v_target.norm AND target_kind = 'lexeme';
        v_new_expr := v_new_expr + 1;
        CONTINUE;
      END IF;
    END IF;

    -- a full child job is closed; the next target opens a new one
    IF v_job IS NOT NULL AND v_in_job >= v_cfg.dispatcher_batch_size THEN
      PERFORM public.d10_synonym_close_child_job_v1(v_job);
      v_jobs := v_jobs || to_jsonb(v_job);
      v_job := NULL;
      v_in_job := 0;
    END IF;
    -- the child job is created with the first target that needs work
    IF v_job IS NULL THEN
      EXIT WHEN v_today >= v_cfg.daily_job_limit;
      EXIT WHEN v_active >= v_cfg.max_concurrent_jobs;
      v_today := v_today + 1;
      v_active := v_active + 1;
      SELECT j.user_id INTO v_user FROM public.synonym_candidate_queue c
      JOIN public.lexeme_processing_jobs j ON j.id = c.source_job_id
      WHERE (c.dispatch_status = 'pending' AND NOT(coalesce(c.verification_evidence,'{}'::jsonb) ? 'stage2_unfinished')) AND lower(btrim(c.target_text)) = v_target.norm
      ORDER BY c.created_at LIMIT 1;
      INSERT INTO public.lexeme_processing_jobs (user_id, input_type, input_text, status,
        total_items, done_items, partial_items, failed_items, skipped_items, summary, created_at, updated_at)
      VALUES (v_user, 'synonym_candidate', '', 'pending', 0, 0, 0, 0, 0,
        jsonb_build_object('created_by', 'd10_synonym_dispatch_v1', 'origin_type', 'synonym_candidate',
          'origin_depth', 1, 'pipeline_version', v_cfg.pipeline_version,
          'ingestion_version', 'd10_synonym_child_job_v1'), now(), now())
      RETURNING id INTO v_job;
    END IF;

    IF v_target.kind = 'expression' THEN
      INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
        normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
      VALUES (v_job, CASE WHEN v_in_catalog THEN v_card.id END, NULL, v_target.norm, v_target.norm,
        CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END, v_target.norm,
        'expression', 'expression', 'pending', 'source_checks', 0, 3,
        jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
          'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
          'expression_in_catalog', v_in_catalog))
      RETURNING id INTO v_item;
      INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
        query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
      SELECT v_job, v_item, NULL, s, 'lemma', CASE WHEN v_in_catalog THEN v_card.normalized_key ELSE v_target.norm END,
        v_target.norm, 'expression', 'pending', 0, 3,
        '{}'::jsonb, '[]'::jsonb, 1
      FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
      v_items := v_items + 1; v_pos := v_pos + 1;
    ELSE
      -- like analyze-text for a single word: one item per known part of
      -- speech that still needs work (not the first homonym!), or one item
      -- without part of speech for a word that is not in the database yet
      IF v_known > 0 THEN
        FOR v_card IN
          SELECT l.id, l.lemma, l.pos FROM public.lexemes l
          WHERE lower(btrim(l.lemma)) = v_target.norm AND coalesce(l.dictionary_status,'active')='active' AND coalesce(l.homograph_key, '') = ''
            AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
            AND (v_force OR NOT (coalesce(l.dictionary_status, '') = 'active' AND coalesce(l.verification_status, '') = ANY (v_accepted)))
          ORDER BY l.pos, l.id
        LOOP
          INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
            normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
          VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, lower(btrim(v_card.lemma)), v_target.norm,
            v_card.pos, 'token', 'pending', 'source_checks', 0, 3,
            jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
              'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1,
              'resolved_lexeme_id', v_card.id, 'resolved_lemma', v_card.lemma, 'resolved_pos', v_card.pos))
          RETURNING id INTO v_item;
          INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
            query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
          SELECT v_job, v_item, v_card.id, s, 'lemma', lower(btrim(v_card.lemma)), v_target.norm, 'token', 'pending', 0, 3,
            '{}'::jsonb, '[]'::jsonb, 1
          FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
          v_items := v_items + 1;
        END LOOP;
      ELSE
        INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
          normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
        VALUES (v_job, NULL, NULL, v_target.norm, v_target.norm, v_target.norm, v_target.norm,
          NULL, 'token', 'pending', 'source_checks', 0, 3,
          jsonb_build_object('ingestion_version', 'd10_synonym_child_job_v1', 'token_start', v_pos, 'token_end', v_pos,
            'match_strategy', 'synonym_candidate', 'origin_type', 'synonym_candidate', 'origin_depth', 1))
        RETURNING id INTO v_item;
        INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
          query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
        SELECT v_job, v_item, NULL, s, 'lemma', v_target.norm, v_target.norm, 'token', 'pending', 0, 3,
          '{}'::jsonb, '[]'::jsonb, 1
        FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
        v_items := v_items + 1;
      END IF;
      v_pos := v_pos + 1;
    END IF;

    UPDATE public.synonym_candidate_queue SET dispatch_status = 'in_child_job', child_job_id = v_job,
      dispatched_at = now(), stage1_status = 'waiting_enrichment', updated_at = now(),
      -- D10_synonym_force_dispatch_v1: the force mark is used once
      verification_evidence = CASE WHEN verification_evidence ? 'force_dispatch_job'
        THEN (verification_evidence - 'force_dispatch_job') || jsonb_build_object('forced_child_job', v_job)
        ELSE verification_evidence END
    WHERE dispatch_status = 'pending' AND source_active AND origin_depth = 0
      AND lower(btrim(target_text)) = v_target.norm AND target_kind = v_target.kind;
    v_targets := v_targets + 1;
    v_in_job := v_in_job + 1;
  END LOOP;

  IF v_job IS NOT NULL THEN
    PERFORM public.d10_synonym_close_child_job_v1(v_job);
    v_jobs := v_jobs || to_jsonb(v_job);
  END IF;
  RETURN jsonb_build_object('ok', true, 'dispatched', jsonb_array_length(v_jobs) > 0, 'child_job_ids', v_jobs,
    'targets', v_targets, 'items', v_items, 'skipped_ready', v_ready, 'not_dispatchable', v_not, 'new_expressions', v_new_expr,
    'daily_limit_reached', v_today >= v_cfg.daily_job_limit,
    'active_child_jobs', v_active, 'max_concurrent_jobs', v_cfg.max_concurrent_jobs);
END
$function$
$new$; END $guard$;