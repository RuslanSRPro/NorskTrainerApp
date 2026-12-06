-- live definition (pg_get_functiondef), overloads: 1

-- args: p_results jsonb, p_model text
CREATE OR REPLACE FUNCTION public.d10_main_sense_ai_record_v1(p_results jsonb, p_model text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  r record;
  q private.d10_main_sense_ai_queue_v1;
  m private.d10_card_main_sense_v1;
  v_outcome text;
  v_n jsonb := '{}'::jsonb;
BEGIN
  FOR r IN SELECT * FROM jsonb_to_recordset(coalesce(p_results, '[]'::jsonb)) AS x(id uuid, entry_id text, confidence text, error text)
  LOOP
    -- only a leased item takes an answer (a late answer after the lease ran out is ignored)
    SELECT * INTO q FROM private.d10_main_sense_ai_queue_v1 WHERE lexeme_id = r.id AND status = 'leased' FOR UPDATE;
    CONTINUE WHEN NOT FOUND;
    SELECT * INTO m FROM private.d10_card_main_sense_v1 WHERE lexeme_id = r.id AND source = 'lexin' FOR UPDATE;
    IF r.error IS NOT NULL OR nullif(btrim(r.entry_id), '') IS NULL THEN
      UPDATE private.d10_main_sense_ai_queue_v1 SET status = CASE WHEN attempts >= 3 THEN 'failed' ELSE 'pending' END,
        lease_until = NULL, last_error = left(coalesce(r.error, 'no_answer'), 300) WHERE lexeme_id = r.id;
      v_outcome := 'retry';
    ELSIF m.id IS NULL OR m.reason = 'confirmed' OR m.main_ref IS DISTINCT FROM q.pinned_ref THEN
      v_outcome := 'stale';          -- no pin, confirmed by hand, or re-pinned since the lease: nothing changes
    ELSIF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(private.d10_main_sense_entries_v1(r.id)) e
                      WHERE e->>'id' = btrim(r.entry_id)) THEN
      v_outcome := 'review_unknown_entry';
    ELSIF btrim(r.entry_id) = m.main_ref THEN
      UPDATE private.d10_card_main_sense_v1 SET reason = 'ai_frequency', decided_at = now() WHERE id = m.id;
      v_outcome := 'agreed';
    ELSIF r.confidence IN ('high', 'medium') THEN
      UPDATE private.d10_card_main_sense_v1 SET
        history = history || jsonb_build_array(jsonb_build_object('main_ref', main_ref, 'reason', reason,
          'decided_at', decided_at, 'replaced_by', p_model)),
        main_ref = btrim(r.entry_id), reason = 'ai_frequency', decided_at = now()
      WHERE id = m.id;
      v_outcome := 'changed';
    ELSE
      v_outcome := 'review_low_confidence';
    END IF;
    IF v_outcome <> 'retry' THEN
      UPDATE private.d10_main_sense_ai_queue_v1 SET
        status = CASE WHEN v_outcome LIKE 'review%' THEN 'review' ELSE 'done' END,
        ai_answer = btrim(r.entry_id), ai_confidence = r.confidence, ai_model = p_model, outcome = v_outcome,
        lease_until = NULL, finished_at = now(), last_error = NULL
      WHERE lexeme_id = r.id;
    END IF;
    v_n := jsonb_set(v_n, ARRAY[v_outcome], to_jsonb(coalesce((v_n->>v_outcome)::integer, 0) + 1));
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'outcomes', v_n);
END $function$
