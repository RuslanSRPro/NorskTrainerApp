-- live definition (pg_get_functiondef), overloads: 1

-- args: p_dry_run boolean, p_limit integer
CREATE OR REPLACE FUNCTION public.d10_family_backfill_job_v1(p_dry_run boolean DEFAULT true, p_limit integer DEFAULT 2000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_job uuid;
  v_user uuid;
  v_c record;
  v_item uuid;
  v_added integer := 0;
  v_total integer;
  v_examples jsonb;
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 5000 THEN
    RAISE EXCEPTION 'INVALID_FAMILY_BACKFILL_LIMIT';
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS d10_family_backfill_candidates_v1 (
    expression_id uuid, lemma text, expression_subtype text, root_lexeme_id uuid, root_article_id bigint
  ) ON COMMIT DROP;
  TRUNCATE d10_family_backfill_candidates_v1;

  INSERT INTO d10_family_backfill_candidates_v1
  SELECT DISTINCT ON (lower(btrim(e.lemma))) e.id, e.lemma, e.expression_subtype::text,
    b.root_lexeme_id, b.source_article_id
  FROM private.lexeme360_expression_roots_v1 b
  JOIN public.lexemes l ON l.id = b.root_lexeme_id AND l.pos = 'verb'
  JOIN public.expression_catalog e ON e.id = b.expression_id
  WHERE b.dictionary_code = 'bm' AND b.source_kind = 'ordbokene_parent_article'
    AND nullif(btrim(e.lemma), '') IS NOT NULL
    AND private.lexeme360_subtype_is_displayable_v1(e.expression_subtype, true)
    AND NOT EXISTS (SELECT 1 FROM public.lexeme_processing_items i WHERE i.expression_id = e.id)
  ORDER BY lower(btrim(e.lemma)), e.id, b.root_lexeme_id, b.source_article_id;

  SELECT count(*) INTO v_total FROM d10_family_backfill_candidates_v1;
  SELECT jsonb_agg(lemma) INTO v_examples
  FROM (SELECT lemma FROM d10_family_backfill_candidates_v1 ORDER BY lemma LIMIT 30) s;

  IF p_dry_run THEN
    RETURN jsonb_build_object('ok', true, 'dry_run', true, 'candidates', v_total,
      'would_add', least(v_total, p_limit), 'examples', coalesce(v_examples, '[]'::jsonb));
  END IF;
  IF v_total = 0 THEN
    RETURN jsonb_build_object('ok', true, 'dry_run', false, 'added', 0);
  END IF;

  SELECT j.user_id INTO v_user FROM public.lexeme_processing_jobs j
  WHERE j.input_type = 'text' AND j.user_id IS NOT NULL ORDER BY j.created_at DESC LIMIT 1;
  IF v_user IS NULL THEN RAISE EXCEPTION 'FAMILY_BACKFILL_NO_USER'; END IF;

  INSERT INTO public.lexeme_processing_jobs (user_id, input_type, input_text, status,
    total_items, done_items, partial_items, failed_items, skipped_items, summary, created_at, updated_at)
  VALUES (v_user, 'text', '', 'pending', 0, 0, 0, 0, 0,
    jsonb_build_object('created_by', 'd10_family_backfill_job_v1', 'origin_type', 'family_backfill',
      'ingestion_version', 'd10_family_dictionary_first_v1'), now(), now())
  RETURNING id INTO v_job;

  FOR v_c IN SELECT * FROM d10_family_backfill_candidates_v1 ORDER BY lemma LIMIT p_limit LOOP
    INSERT INTO private.d10_job_family_injections_v1 (job_id, expression_id, root_lexeme_id, root_article_id)
    VALUES (v_job, v_c.expression_id, v_c.root_lexeme_id, v_c.root_article_id)
    ON CONFLICT (job_id, expression_id) DO NOTHING;

    INSERT INTO public.lexeme_processing_items (job_id, expression_id, lexeme_id, raw_input, normalized_input,
      normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
    VALUES (v_job, v_c.expression_id, NULL, v_c.lemma, lower(btrim(v_c.lemma)), lower(btrim(v_c.lemma)),
      v_c.lemma, 'expression', 'expression', 'pending', 'source_checks', 0, 3,
      jsonb_build_object('match_strategy', 'lexeme360_family_injection',
        'expression_subtype', v_c.expression_subtype,
        'root_lexeme_id', v_c.root_lexeme_id, 'root_article_id', v_c.root_article_id,
        'identity_source', 'ordbokene_parent_article_binding_v1', 'family_backfill', true))
    RETURNING id INTO v_item;

    UPDATE private.d10_job_family_injections_v1 SET item_id = v_item
    WHERE job_id = v_job AND expression_id = v_c.expression_id;

    INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form,
      query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
    SELECT v_job, v_item, NULL, s, 'lemma', lower(btrim(v_c.lemma)), v_c.lemma, 'expression',
      'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
    FROM unnest(ARRAY['NAOB','Ordbokene','Lexin','Språkrådet','Wiktionary']) AS s;
    v_added := v_added + 1;
  END LOOP;

  UPDATE public.lexeme_processing_jobs SET total_items = v_added, updated_at = now() WHERE id = v_job;
  RETURN jsonb_build_object('ok', true, 'dry_run', false, 'job_id', v_job, 'added', v_added,
    'candidates', v_total);
END;
$function$
