BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '15s';

DO $migration$
DECLARE
  definition text := pg_get_functiondef('public.d10_frequency_enqueue_job_v1(uuid)'::regprocedure);
  current_body text := (SELECT prosrc FROM pg_proc
    WHERE oid = 'public.d10_frequency_enqueue_job_v1(uuid)'::regprocedure);
  baseline text := $baseline$DECLARE v_n integer := 0; v_m integer := 0;
BEGIN
  IF p_job_id IS NULL THEN RETURN 0; END IF;
  INSERT INTO private.d10_frequency_queue_v1 (lexeme_id, job_id)
  SELECT DISTINCT i.lexeme_id, p_job_id FROM public.lexeme_processing_items i
  JOIN public.lexemes l ON l.id = i.lexeme_id AND coalesce(l.is_learning_lexeme, true)
  WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM private.d10_entity_frequency_v1 f WHERE f.lexeme_id = i.lexeme_id)
  ON CONFLICT (lexeme_id) WHERE lexeme_id IS NOT NULL DO UPDATE SET job_id = excluded.job_id,
    status = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 'pending' ELSE private.d10_frequency_queue_v1.status END,
    attempts = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 0 ELSE private.d10_frequency_queue_v1.attempts END;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  INSERT INTO private.d10_frequency_queue_v1 (expression_id, job_id)
  SELECT DISTINCT x.expression_id, p_job_id FROM (
    SELECT i.expression_id FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id AND i.expression_id IS NOT NULL
    UNION SELECT fi.expression_id FROM private.d10_job_family_injections_v1 fi WHERE fi.job_id = p_job_id) x
  WHERE NOT EXISTS (SELECT 1 FROM private.d10_entity_frequency_v1 f WHERE f.expression_id = x.expression_id)
  ON CONFLICT (expression_id) WHERE expression_id IS NOT NULL DO UPDATE SET job_id = excluded.job_id,
    status = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 'pending' ELSE private.d10_frequency_queue_v1.status END,
    attempts = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 0 ELSE private.d10_frequency_queue_v1.attempts END;
  GET DIAGNOSTICS v_m = ROW_COUNT;
  RETURN v_n + v_m;
END$baseline$;
  updated_body text := $updated$
-- D10 M307: refresh explicitly audited cards while preserving the existing fill path.
DECLARE v_n integer := 0; v_m integer := 0;
  audit_start timestamptz;
BEGIN
  IF p_job_id IS NULL THEN RETURN 0; END IF;
  SELECT created_at INTO audit_start FROM public.lexeme_processing_jobs
    WHERE id = p_job_id AND input_type = 'text' AND summary->'isolated_mode' = 'true'::jsonb
      AND status IN ('completed','needs_manual_review');
  IF audit_start IS NOT NULL THEN
    INSERT INTO private.d10_frequency_queue_v1 AS q (lexeme_id, job_id)
    SELECT DISTINCT i.lexeme_id, p_job_id FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id AND coalesce(l.is_learning_lexeme, true)
    WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL
      AND (NOT EXISTS (SELECT 1 FROM private.d10_entity_frequency_v1 f WHERE f.lexeme_id = i.lexeme_id)
        OR (audit_start IS NOT NULL AND i.match_type = 'token' AND i.current_stage = 'semantic_audit'))
    ON CONFLICT (lexeme_id) WHERE lexeme_id IS NOT NULL DO UPDATE
      SET job_id = excluded.job_id, status = 'pending', attempts = 0,
          enqueued_at = now(), lease_until = NULL, last_error = NULL, done_at = NULL
      WHERE q.status IN ('done','failed') AND q.job_id IS DISTINCT FROM excluded.job_id
        AND (audit_start IS NULL OR q.enqueued_at < audit_start);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    INSERT INTO private.d10_frequency_queue_v1 AS q (expression_id, job_id)
    SELECT DISTINCT x.expression_id, p_job_id FROM (
      SELECT i.expression_id FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id AND i.expression_id IS NOT NULL
      UNION SELECT fi.expression_id FROM private.d10_job_family_injections_v1 fi WHERE fi.job_id = p_job_id) x
    WHERE (NOT EXISTS (SELECT 1 FROM private.d10_entity_frequency_v1 f WHERE f.expression_id = x.expression_id)
        OR (audit_start IS NOT NULL AND EXISTS (SELECT 1 FROM public.lexeme_processing_items ai
          WHERE ai.job_id = p_job_id AND ai.expression_id = x.expression_id
            AND ai.current_stage = 'semantic_audit' AND ai.match_type = 'expression' AND ai.lexeme_id IS NOT NULL)))
    ON CONFLICT (expression_id) WHERE expression_id IS NOT NULL DO UPDATE
      SET job_id = excluded.job_id, status = 'pending', attempts = 0,
          enqueued_at = now(), lease_until = NULL, last_error = NULL, done_at = NULL
      WHERE q.status IN ('done','failed') AND q.job_id IS DISTINCT FROM excluded.job_id
        AND (audit_start IS NULL OR q.enqueued_at < audit_start);
    GET DIAGNOSTICS v_m = ROW_COUNT;
    RETURN v_n + v_m;
  END IF;

  INSERT INTO private.d10_frequency_queue_v1 (lexeme_id, job_id)
  SELECT DISTINCT i.lexeme_id, p_job_id FROM public.lexeme_processing_items i
  JOIN public.lexemes l ON l.id = i.lexeme_id AND coalesce(l.is_learning_lexeme, true)
  WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM private.d10_entity_frequency_v1 f WHERE f.lexeme_id = i.lexeme_id)
  ON CONFLICT (lexeme_id) WHERE lexeme_id IS NOT NULL DO UPDATE SET job_id = excluded.job_id,
    status = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 'pending' ELSE private.d10_frequency_queue_v1.status END,
    attempts = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 0 ELSE private.d10_frequency_queue_v1.attempts END;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  INSERT INTO private.d10_frequency_queue_v1 (expression_id, job_id)
  SELECT DISTINCT x.expression_id, p_job_id FROM (
    SELECT i.expression_id FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id AND i.expression_id IS NOT NULL
    UNION SELECT fi.expression_id FROM private.d10_job_family_injections_v1 fi WHERE fi.job_id = p_job_id) x
  WHERE NOT EXISTS (SELECT 1 FROM private.d10_entity_frequency_v1 f WHERE f.expression_id = x.expression_id)
  ON CONFLICT (expression_id) WHERE expression_id IS NOT NULL DO UPDATE SET job_id = excluded.job_id,
    status = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 'pending' ELSE private.d10_frequency_queue_v1.status END,
    attempts = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 0 ELSE private.d10_frequency_queue_v1.attempts END;
  GET DIAGNOSTICS v_m = ROW_COUNT;
  RETURN v_n + v_m;
END
$updated$;
BEGIN
  IF replace(current_body, chr(13), '') = updated_body THEN
    RETURN;
  END IF;
  IF btrim(replace(current_body, chr(13), ''), E' \n\t') <> baseline
     OR cardinality(string_to_array(definition, current_body)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected frequency enqueue definition';
  END IF;
  EXECUTE replace(definition, current_body, updated_body);
END;
$migration$;

DO $forms$
DECLARE
  obj regprocedure := 'public.d10_expression_component_forms_v1(uuid[])'::regprocedure;
  body text := (SELECT prosrc FROM pg_proc WHERE oid=obj);
  def text := pg_get_functiondef(obj);
  expected text := $old$
BEGIN
  IF p_expression_ids IS NULL OR cardinality(p_expression_ids) > 200 THEN
    RAISE EXCEPTION 'INVALID_EXPRESSION_COMPONENT_FORMS_REQUEST';
  END IF;
  RETURN QUERY
  SELECT r.expression_id, r.root_lexeme_id, l.lemma, f.pos, f.article_id, f.form_key, f.primary_values, f.alternative_values
  FROM private.lexeme360_expression_roots_v1 r
  JOIN public.lexemes l ON l.id = r.root_lexeme_id AND coalesce(l.dictionary_status, 'active') = 'active'
  JOIN public.lexeme_form_display_v2 f ON f.lexeme_id = r.root_lexeme_id AND f.dictionary_code = 'bm'
  WHERE r.expression_id = ANY (p_expression_ids)
    AND r.source_kind IN ('naob_parent_article', 'ordbokene_parent_article')
  ORDER BY r.expression_id, r.root_lexeme_id, f.form_key;
END $old$;
  candidate text := $new$
BEGIN
  IF p_expression_ids IS NULL OR cardinality(p_expression_ids) > 200 THEN
    RAISE EXCEPTION 'INVALID_EXPRESSION_COMPONENT_FORMS_REQUEST';
  END IF;
  RETURN QUERY
  SELECT r.expression_id, r.root_lexeme_id, l.lemma, f.pos, f.article_id, f.form_key, f.primary_values, f.alternative_values
  FROM private.lexeme360_expression_roots_v1 r
  JOIN public.lexemes l ON l.id = r.root_lexeme_id AND coalesce(l.dictionary_status, 'active') = 'active'
  JOIN public.lexeme_form_display_v2 f ON f.lexeme_id = r.root_lexeme_id AND f.dictionary_code = 'bm'
  WHERE r.expression_id = ANY (p_expression_ids)
    AND r.source_kind IN ('naob_parent_article', 'ordbokene_parent_article')
  UNION ALL
  -- M307: a component is not a 360 parent. NULL explicitly denotes the fallback.
  SELECT e.id, NULL::uuid, h.lemma, v.pos, v.article_id, v.form_key, v.primary_values, v.alternative_values
  FROM public.expression_catalog e
  CROSS JOIN LATERAL (
    SELECT candidates.*, count(*) OVER () AS identities FROM (
      SELECT DISTINCT a.id, a.lemma, b.article_id
      FROM public.lexemes a
      JOIN public.lexeme_form_display_v2 b ON b.lexeme_id = a.id
        AND b.dictionary_code = 'bm' AND b.pos = 'verb' AND b.article_id IS NOT NULL
      WHERE a.lemma = split_part(regexp_replace(e.normalized_key, '^å +', ''), ' ', 1)
        AND a.pos = 'verb' AND coalesce(a.dictionary_status,'active') = 'active'
    ) candidates
  ) h
  JOIN public.lexeme_form_display_v2 v ON v.lexeme_id = h.id AND v.article_id = h.article_id
    AND v.dictionary_code = 'bm' AND v.pos = 'verb'
  WHERE e.id = ANY(p_expression_ids) AND h.identities = 1
    AND EXISTS (SELECT FROM public.lexeme_form_display_v2 inf
      WHERE inf.lexeme_id=h.id AND inf.article_id=h.article_id AND inf.pos='verb'
        AND inf.dictionary_code='bm' AND inf.form_key='infinitive'
        AND h.lemma=ANY(inf.primary_values || inf.alternative_values))
    AND NOT EXISTS (
      SELECT FROM private.lexeme360_expression_roots_v1 rr
      JOIN public.lexemes ll ON ll.id=rr.root_lexeme_id
      WHERE rr.expression_id=e.id AND rr.source_kind IN ('naob_parent_article','ordbokene_parent_article')
        AND coalesce(ll.dictionary_status,'active')='active'
        AND (ll.pos='verb' OR ll.lemma=ANY(string_to_array(e.normalized_key,' '))))
  ORDER BY 1,2,6;
END $new$;
BEGIN
  IF replace(body,chr(13),'')=candidate THEN RETURN; END IF;
  IF btrim(replace(body,chr(13),''),E' \n\t') <> btrim(expected,E' \n\t')
     OR cardinality(string_to_array(def,body))<>2 THEN
    RAISE EXCEPTION 'Unexpected component forms definition';
  END IF;
  EXECUTE replace(def,body,candidate);
END;
$forms$;
COMMIT;
