-- 20261114150000_d10_job_stage2_resolver_v2  (C-1114-08, decided 14.11.2026; after 20261114140000)
-- d10_job_stage2_pull_v1: a head word added to stage 2 that did not pass the admission no longer holds the job (its
-- Ordbøkene chain never runs, so the expression could never be looked up again): that expression goes back to the
-- old path. Everything else as in 20261114140000. The time limit is gone from pipeline-supervisor (decided 14.11:
-- no limit on the work; only a stalled resolver - no new answer for 60 min - gives the rest back).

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
      -- C-1114-08: the head word did not pass the admission in this job, its Ordbøkene chain never runs: the expression
      -- does not hold the job; it goes back to the old path (no stage2 mark, the head word is looked up as before)
      UPDATE public.synonym_candidate_queue c SET
        verification_evidence = (c.verification_evidence - 'stage2_job')
          || jsonb_build_object('stage2_released', p_job_id, 'stage2_released_reason', 'head_word_not_admitted'),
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
