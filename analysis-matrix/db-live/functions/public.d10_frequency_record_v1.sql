-- live definition (pg_get_functiondef), overloads: 1

-- args: p_results jsonb
CREATE OR REPLACE FUNCTION public.d10_frequency_record_v1(p_results jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  r jsonb; s jsonb; v_lex uuid; v_exp uuid; v_done integer := 0; v_failed integer := 0;
  v_offset numeric := private.d10_subtitles_offset_v1();
BEGIN
  IF jsonb_typeof(p_results) <> 'array' THEN RAISE EXCEPTION 'D10_FREQUENCY_RESULTS'; END IF;
  FOR r IN SELECT * FROM jsonb_array_elements(p_results) LOOP
    v_lex := CASE WHEN r ->> 'kind' = 'word' THEN (r ->> 'id')::uuid END;
    v_exp := CASE WHEN r ->> 'kind' = 'expression' THEN (r ->> 'id')::uuid END;
    IF nullif(r ->> 'error', '') IS NOT NULL OR jsonb_typeof(r -> 'sources') <> 'array' THEN
      UPDATE private.d10_frequency_queue_v1 SET status = CASE WHEN attempts >= 3 THEN 'failed' ELSE 'pending' END,
        lease_until = NULL, last_error = left(coalesce(r ->> 'error', 'no sources'), 500)
      WHERE id = (r ->> 'queue_id')::bigint;
      v_failed := v_failed + 1;
      CONTINUE;
    END IF;
    FOR s IN SELECT * FROM jsonb_array_elements(r -> 'sources') LOOP
      IF v_lex IS NOT NULL THEN
        INSERT INTO private.d10_entity_frequency_v1 (lexeme_id, source, method, raw, ipm, zipf, terms, measured_at)
        VALUES (v_lex, s ->> 'source', s ->> 'method', (s ->> 'raw')::numeric, (s ->> 'ipm')::numeric,
          (s ->> 'zipf')::numeric, coalesce(s -> 'terms', '[]'::jsonb), now())
        ON CONFLICT (lexeme_id, source) WHERE lexeme_id IS NOT NULL DO UPDATE SET method = excluded.method,
          raw = excluded.raw, ipm = excluded.ipm, zipf = excluded.zipf, terms = excluded.terms, measured_at = now();
      ELSE
        INSERT INTO private.d10_entity_frequency_v1 (expression_id, source, method, raw, ipm, zipf, terms, measured_at)
        VALUES (v_exp, s ->> 'source', s ->> 'method', (s ->> 'raw')::numeric, (s ->> 'ipm')::numeric,
          (s ->> 'zipf')::numeric, coalesce(s -> 'terms', '[]'::jsonb), now())
        ON CONFLICT (expression_id, source) WHERE expression_id IS NOT NULL DO UPDATE SET method = excluded.method,
          raw = excluded.raw, ipm = excluded.ipm, zipf = excluded.zipf, terms = excluded.terms, measured_at = now();
      END IF;
    END LOOP;
    PERFORM private.d10_entity_level_compute_v1(v_lex, v_exp, v_offset);
    UPDATE private.d10_frequency_queue_v1 SET status = 'done', done_at = now(), lease_until = NULL, last_error = NULL
    WHERE id = (r ->> 'queue_id')::bigint;
    v_done := v_done + 1;
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'done', v_done, 'failed', v_failed);
END $function$
