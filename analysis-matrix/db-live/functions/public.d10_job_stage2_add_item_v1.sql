-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_norm text, p_kind text, p_expression_id uuid, p_lexeme_id uuid, p_pos text, p_origin text, OUT o_item_id uuid, OUT o_added boolean
CREATE OR REPLACE FUNCTION public.d10_job_stage2_add_item_v1(p_job_id uuid, p_norm text, p_kind text, p_expression_id uuid, p_lexeme_id uuid, p_pos text, p_origin text, OUT o_item_id uuid, OUT o_added boolean)
 RETURNS record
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
  IF EXISTS(SELECT 1 FROM public.lexeme_processing_jobs j WHERE j.id=p_job_id
    AND (j.summary ? 'stage2_synonyms_at' OR j.summary->>'stage2_synonym_membership_closed'='true')) THEN
    SELECT i.id INTO o_item_id FROM public.lexeme_processing_items i WHERE i.job_id=p_job_id
      AND ((p_kind='expression' AND i.expression_id=p_expression_id)
        OR (p_kind<>'expression' AND i.lexeme_id=p_lexeme_id AND p_lexeme_id IS NOT NULL)) LIMIT 1;
    RETURN;
  END IF;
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
$function$
