-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_synonym_after_job_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_job public.lexeme_processing_jobs%rowtype;
  v_collected integer := 0;
  v_done integer := 0;
  v_deferred integer := 0;
  v_cleared integer := 0;
  v_in_job integer := 0;
  v_dispatch jsonb := '{}'::jsonb;
  v_pairs jsonb := '{}'::jsonb;
  v_bm jsonb := '{}'::jsonb;
BEGIN
  SELECT * INTO v_job FROM public.lexeme_processing_jobs WHERE id = p_job_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;

  -- C-1114-05: a two-stage job collected its synonyms at the start of stage 2 (d10_job_stage2_synonyms_v1)
  IF coalesce(v_job.summary, '{}'::jsonb) ? 'stage2_synonyms_at' THEN
    v_bm := jsonb_build_object('ok', true, 'skipped', 'collected_at_stage2');
  ELSE
  v_collected := public.d10_synonym_collect_job_v1(p_job_id);
  -- D10 30.10.2026 (agreed): synonyms of ordinary words from Bokmålsordboka
  -- (gloss items that are a list of words); never breaks the job
  BEGIN
    v_bm := public.d10_synonym_bm_collect_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_bm := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;
  END IF;

  IF v_job.input_type = 'synonym_candidate' THEN
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'enrichment_done',
      enrichment_done_at = now(),
      target_entity_ids = public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)), c.target_kind),
      updated_at = now()
    WHERE c.child_job_id = p_job_id AND c.dispatch_status = 'in_child_job';
    GET DIAGNOSTICS v_done = ROW_COUNT;
    -- cards CREATED by this child job: no family 360, no own synonyms yet
    INSERT INTO private.d10_deferred_enrichment_v1 (lexeme_id, facets, reason, job_id)
    SELECT DISTINCT i.lexeme_id, ARRAY['family_360'], 'synonym_child_job', p_job_id
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL AND l.created_at >= v_job.created_at
    ON CONFLICT (lexeme_id) DO NOTHING;
    GET DIAGNOSTICS v_deferred = ROW_COUNT;
  ELSE
    -- a normal job processes everything (family 360 included)
    DELETE FROM private.d10_deferred_enrichment_v1 d
    USING public.lexeme_processing_items i
    WHERE i.job_id = p_job_id AND i.lexeme_id = d.lexeme_id
      -- C-1114-05: only the stage-1 words got their family 360 in this job
      AND NOT public.d10_item_stage2_v1(i.id)
      AND v_job.status='completed'
      AND EXISTS(SELECT 1 FROM private.synonym_family_completed_v1 f WHERE f.job_id=p_job_id)
      AND NOT EXISTS(SELECT 1 FROM public.pipeline_supervisor_state s WHERE s.job_id=p_job_id
        AND coalesce(s.enrichment_offsets->>'__d10_family_injection_skipped_v1__','0')='1')
      AND EXISTS(SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE e.job_id=p_job_id AND e.item_id=i.id AND e.chain='ordbokene' AND e.status IN ('done','no_data'))
      AND NOT EXISTS(SELECT 1 FROM private.d10_job_enrichment_item_state_v1 e
        WHERE e.job_id=p_job_id AND e.status NOT IN ('done','no_data'));
    GET DIAGNOSTICS v_cleared = ROW_COUNT;
    -- C-1114-05: synonym targets processed in stage 2 of THIS job record their cards, as after a child job
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'enrichment_done',
      enrichment_done_at = now(),
      target_entity_ids = public.d10_synonym_target_entities_v1(lower(btrim(c.target_text)), c.target_kind),
      updated_at = now()
    WHERE c.child_job_id = p_job_id AND c.dispatch_status = 'in_child_job';
    GET DIAGNOSTICS v_in_job = ROW_COUNT;
    -- cards CREATED by the stage-2 synonym items: no family 360, no own synonyms yet (as in a child job)
    INSERT INTO private.d10_deferred_enrichment_v1 (lexeme_id, facets, reason, job_id)
    SELECT DISTINCT i.lexeme_id, ARRAY['family_360'], 'synonym_stage2', p_job_id
    FROM private.d10_job_stage2_items_v1 s
    JOIN public.lexeme_processing_items i ON i.id = s.item_id
    JOIN public.lexemes l ON l.id = i.lexeme_id
    WHERE s.job_id = p_job_id AND i.lexeme_id IS NOT NULL AND l.created_at >= v_job.created_at
      AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items o
        WHERE o.job_id = p_job_id AND o.lexeme_id = i.lexeme_id AND NOT public.d10_item_stage2_v1(o.id))
    ON CONFLICT (lexeme_id) DO NOTHING;
  END IF;

  -- D10_synonym_force_dispatch_v1 (02.11.2026, agreed): a text analysis ALWAYS sends the target cards of its
  -- candidates to a child job again (fresh translations and data), even when they are ready. Only the candidates
  -- this job collected (source_job_id), active, depth 0, already enriched or skipped as ready. Child jobs
  -- (input_type synonym_candidate) never force, so there is no chain. Waiting pairs of these candidates are
  -- superseded, parked ones included (no AI on data that is about to change); new pairs are prepared after the
  -- child job.
  IF coalesce(v_job.input_type, '') <> 'synonym_candidate'
    AND NOT (coalesce(v_job.summary,'{}'::jsonb) ? 'stage2_synonyms_at')
    AND coalesce(v_job.summary->>'stage2_synonym_membership_closed','false') <> 'true' THEN
    -- D10_synonym_budget_v1: candidates of a text analysis are marked; their pairs do not count in the daily AI
    -- limit for 24 h (the whole-base walk does not go through here and stays limited)
    UPDATE public.synonym_candidate_queue c SET verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb)
        || jsonb_build_object('analysis_job', p_job_id, 'analysis_at', now()), updated_at = now()
    WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0;
    WITH f AS (
      UPDATE public.synonym_candidate_queue c SET dispatch_status = 'pending', stage1_status = 'candidate',
        verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb)
          || jsonb_build_object('force_dispatch_job', p_job_id, 'force_dispatch_at', now(),
               'force_dispatch_from', c.dispatch_status),
        updated_at = now()
      WHERE c.source_job_id = p_job_id AND c.source_active AND c.origin_depth = 0
        AND c.dispatch_status IN ('enrichment_done', 'skipped_ready')
        -- C-1114-05: targets just processed in stage 2 of this job are fresh: not sent to a child job again
        AND c.child_job_id IS DISTINCT FROM p_job_id
      RETURNING c.id
    )
    UPDATE public.synonym_pair_v1 p SET status = 'superseded', rule_reason = 'force_dispatch', lease_token = NULL,
      lease_until = NULL, updated_at = now()
    FROM f WHERE p.candidate_id = f.id AND p.status IN ('queued', 'retry_wait');
  END IF;

  -- C-1201-09: synonyms the user re-ran as an ordinary analysis (this job) go back to the dispatcher now that their
  -- target words went through it: ready targets are recorded (skipped_ready), unready ones are parked again
  UPDATE public.synonym_candidate_queue c SET dispatch_status = 'pending', stage1_status = 'candidate', child_job_id = NULL,
    verification_evidence = (c.verification_evidence - 'stage2_unfinished' - 'stage2_unfinished_at' - 'stage2_unfinished_reason')
      || jsonb_build_object('manual_rerun_done_at', now()),
    updated_at = now()
  WHERE c.verification_evidence ->> 'manual_rerun_job' = p_job_id::text AND c.origin_depth = 0
    AND (c.dispatch_status = 'not_dispatchable'
      OR (c.dispatch_status IN ('enrichment_done', 'skipped_ready') AND c.target_entity_ids = '[]'::jsonb));
  v_dispatch := public.d10_synonym_dispatch_v1(p_job_id);

  -- D10 28.10.2026 (stage A): pairs for verification; never breaks the job
  BEGIN
    v_pairs := public.d10_synonym_prepare_for_job_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    v_pairs := jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
  END;

  IF v_bm->>'ok'='false' THEN
    PERFORM public.d10_synonym_job_error_v1(p_job_id,v_bm->>'error');
  ELSE
    UPDATE private.synonym_job_retry_v1 SET status='done',last_error=NULL,updated_at=now() WHERE job_id=p_job_id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'collected', v_collected, 'enrichment_done', v_done,
    'deferred_marked', v_deferred, 'deferred_cleared', v_cleared, 'in_job_done', v_in_job, 'dispatch', v_dispatch, 'pairs', v_pairs,
    'bm', v_bm);
EXCEPTION WHEN OTHERS THEN
  PERFORM public.d10_synonym_job_error_v1(p_job_id,SQLSTATE || ':' || SQLERRM);
  RETURN jsonb_build_object('ok', false, 'error', SQLSTATE || ':' || SQLERRM);
END
$function$
