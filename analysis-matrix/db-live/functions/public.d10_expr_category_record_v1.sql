-- live definition (pg_get_functiondef), overloads: 1

-- args: p_results jsonb, p_model text
CREATE OR REPLACE FUNCTION public.d10_expr_category_record_v1(p_results jsonb, p_model text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  r record;
  q private.d10_expr_category_queue_v1;
  e record;
  v_outcome text;
  v_n jsonb := '{}'::jsonb;
BEGIN
  FOR r IN SELECT * FROM jsonb_to_recordset(coalesce(p_results, '[]'::jsonb)) AS x(id uuid, category text, confidence text, error text)
  LOOP
    SELECT * INTO q FROM private.d10_expr_category_queue_v1 WHERE expression_id = r.id FOR UPDATE;
    CONTINUE WHEN NOT FOUND;
    SELECT id, category, category_source INTO e FROM public.expression_catalog WHERE id = r.id FOR UPDATE;
    IF r.error IS NOT NULL OR r.category IS NULL THEN
      UPDATE private.d10_expr_category_queue_v1 SET status = CASE WHEN attempts >= 3 THEN 'failed' ELSE 'pending' END,
        lease_until = NULL, last_error = left(coalesce(r.error, 'no_answer'), 300) WHERE expression_id = r.id;
      v_outcome := 'retry';
    -- C-1118-05: a category set by the source (NAOB label «ordtak» -> proverb) is not changed by the AI
    ELSIF e.category_source = 'naob_ordtak' THEN
      v_outcome := 'source_kept';
    ELSIF r.category = 'unsure' OR NOT private.d10_expr_category_allowed_v1(r.category) THEN
      v_outcome := 'review_unsure';
    ELSIF q.reason = 'missing' THEN
      IF e.category IS NULL THEN
        UPDATE public.expression_catalog SET category = r.category, category_source = 'ai', category_confidence = r.confidence,
          category_updated_at = now() WHERE id = r.id;
        v_outcome := 'set';
      ELSE
        v_outcome := 'already_set';
      END IF;
    ELSIF r.category = e.category THEN
      UPDATE public.expression_catalog SET category_confidence = r.confidence, category_updated_at = now() WHERE id = r.id;
      v_outcome := 'confirmed';
    ELSIF r.confidence = 'high' THEN
      UPDATE public.expression_catalog SET
        category_history = category_history || jsonb_build_array(jsonb_build_object('category', e.category,
          'source', e.category_source, 'replaced_at', now(), 'replaced_by', p_model)),
        category = r.category, category_source = 'ai', category_confidence = r.confidence, category_updated_at = now()
      WHERE id = r.id;
      v_outcome := 'changed';
    ELSE
      v_outcome := 'review_disagree';
    END IF;
    IF v_outcome <> 'retry' THEN
      UPDATE private.d10_expr_category_queue_v1 SET
        status = CASE WHEN v_outcome LIKE 'review%' THEN 'review' ELSE 'done' END,
        ai_answer = r.category, ai_confidence = r.confidence, ai_model = p_model, outcome = v_outcome,
        lease_until = NULL, finished_at = now(), last_error = NULL
      WHERE expression_id = r.id;
    END IF;
    v_n := jsonb_set(v_n, ARRAY[v_outcome], to_jsonb(coalesce((v_n->>v_outcome)::integer, 0) + 1));
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'outcomes', v_n);
END $function$
