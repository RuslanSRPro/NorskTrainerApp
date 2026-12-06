-- live definition (pg_get_functiondef), overloads: 1

-- args: p_item_id uuid, p_outcome text, p_pos text[], p_evidence jsonb
CREATE OR REPLACE FUNCTION public.d10_resolve_surface_probe_v1(p_item_id uuid, p_outcome text, p_pos text[] DEFAULT '{}'::text[], p_evidence jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_job_id uuid;
  v_item public.lexeme_processing_items%ROWTYPE;
  v_pos text;
  v_new_id uuid;
  v_cloned integer := 0;
  v_attempts integer;
  v_reason text;
BEGIN
  IF p_outcome IS NULL OR p_outcome NOT IN ('split', 'no_headword', 'retry') THEN
    RAISE EXCEPTION 'INVALID_SURFACE_PROBE_OUTCOME: %', p_outcome;
  END IF;

  SELECT i.job_id INTO v_job_id
  FROM public.lexeme_processing_items i WHERE i.id = p_item_id;
  IF v_job_id IS NULL THEN
    RAISE EXCEPTION 'SURFACE_PROBE_NOT_FOUND: %', p_item_id;
  END IF;

  -- Same lock as expand_multi_pos_occurrences_for_job (step B): clones of one
  -- job are never created by two calls at once.
  PERFORM pg_advisory_xact_lock(hashtextextended(v_job_id::text, 1010));

  SELECT * INTO v_item
  FROM public.lexeme_processing_items i
  WHERE i.id = p_item_id
  FOR UPDATE;

  -- Already resolved (a repeated tick): nothing to do, no new clones.
  IF v_item.current_stage IS DISTINCT FROM 'surface_probe'
     OR v_item.result_summary->>'match_strategy' IS DISTINCT FROM 'surface_as_lemma_probe' THEN
    RETURN jsonb_build_object('ok', true, 'item_id', p_item_id, 'already_resolved', true,
      'closed', false, 'cloned', 0);
  END IF;

  IF p_outcome = 'retry' THEN
    v_attempts := coalesce(v_item.attempt_count, 0) + 1;
    IF v_attempts < coalesce(v_item.max_attempts, 3) THEN
      UPDATE public.lexeme_processing_items
      SET attempt_count = v_attempts,
          last_error = left(coalesce(p_evidence->>'error', 'Ordbokene lookup failed'), 500),
          updated_at = now()
      WHERE id = p_item_id;
      RETURN jsonb_build_object('ok', true, 'item_id', p_item_id, 'outcome', 'retry',
        'attempt', v_attempts, 'closed', false, 'cloned', 0);
    END IF;
    v_reason := 'surface_probe_lookup_failed';
  ELSIF p_outcome = 'no_headword' THEN
    v_reason := 'surface_probe_no_headword';
  ELSE
    v_reason := 'surface_probe_split';
    FOREACH v_pos IN ARRAY coalesce(p_pos, '{}'::text[]) LOOP
      IF v_pos IS NULL OR v_pos NOT IN ('noun', 'verb', 'adjective') THEN
        CONTINUE;
      END IF;
      -- One item per (job, lemma, part of speech), as in step B.
      IF EXISTS (
        SELECT 1 FROM public.lexeme_processing_items x
        WHERE x.job_id = v_item.job_id
          AND lower(btrim(x.normalized_lemma)) = lower(btrim(v_item.normalized_lemma))
          AND x.pos = v_pos
      ) THEN
        CONTINUE;
      END IF;

      INSERT INTO public.lexeme_processing_items (
        job_id, lexeme_id, expression_id, raw_input, normalized_input,
        normalized_lemma, surface_form, pos, match_type, status,
        current_stage, attempt_count, max_attempts, result_summary
      ) VALUES (
        v_item.job_id, NULL, NULL, v_item.raw_input, v_item.normalized_input,
        v_item.normalized_lemma, v_item.surface_form, v_pos, 'token', 'pending',
        'source_checks', 0, 3,
        jsonb_build_object(
          'ingestion_version', v_item.result_summary->'ingestion_version',
          'token_start', v_item.result_summary->'token_start',
          'token_end', v_item.result_summary->'token_end',
          'match_strategy', 'surface_as_lemma_probe_clone',
          'cloned_from_item_id', v_item.id,
          'clone_reason', 'surface_as_lemma_probe_split',
          'clone_version', 'd10_surface_probe_v1',
          'probe_headword_pos', p_evidence->'headword_pos'
        )
      ) RETURNING id INTO v_new_id;

      INSERT INTO public.lexeme_source_checks (
        job_id, item_id, lexeme_id, source, stage, query, surface_form,
        query_type, status, attempt_count, max_attempts, evidence, urls,
        verification_version
      )
      SELECT v_item.job_id, v_new_id, NULL, source_name, 'lemma',
        v_item.normalized_lemma, v_item.surface_form, 'token', 'pending', 0, 3,
        '{}'::jsonb, '[]'::jsonb, 1
      FROM unnest(ARRAY['NAOB', 'Ordbokene', 'Lexin', 'Språkrådet', 'Wiktionary']) AS sources(source_name);

      v_cloned := v_cloned + 1;
    END LOOP;
  END IF;

  -- Close the probe: rejected by design, like a function word (excluded by
  -- the completion snapshot v2 and by pipeline-supervisor).
  UPDATE public.lexeme_processing_items
  SET status = 'done',
      current_stage = 'admission_gate',
      finished_at = coalesce(finished_at, now()),
      updated_at = now(),
      result_summary = coalesce(result_summary, '{}'::jsonb) || jsonb_build_object(
        'promotion_status', 'not_promoted',
        'admission_status', 'rejected',
        'admission_reason', v_reason,
        'admission_decision', jsonb_build_object(
          'admit', false, 'status', 'rejected', 'rule_type', 'surface_probe',
          'reason', v_reason),
        'surface_probe_outcome', p_outcome,
        'surface_probe_clones', v_cloned,
        'surface_probe_evidence', coalesce(p_evidence, '{}'::jsonb),
        'promotion_version', 'd10_surface_probe_v1')
  WHERE id = p_item_id;

  UPDATE public.lexeme_processing_jobs j
  SET total_items = (SELECT count(*) FROM public.lexeme_processing_items i
                     WHERE i.job_id = v_item.job_id),
      updated_at = now()
  WHERE j.id = v_item.job_id;

  RETURN jsonb_build_object('ok', true, 'item_id', p_item_id, 'outcome', p_outcome,
    'reason', v_reason, 'closed', true, 'cloned', v_cloned);
END;
$function$
