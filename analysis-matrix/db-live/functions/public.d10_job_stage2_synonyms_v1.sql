-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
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
