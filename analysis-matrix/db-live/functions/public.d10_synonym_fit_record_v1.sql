-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lease_token uuid, p_rows jsonb, p_model text, p_prompt_version text
CREATE OR REPLACE FUNCTION public.d10_synonym_fit_record_v1(p_lease_token uuid, p_rows jsonb, p_model text, p_prompt_version text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_done integer := 0; v_back integer; v_keys text[]; r record; v_pub integer := 0;
BEGIN
  WITH ans AS (
    SELECT a->>'fit_key' AS k, (a->>'uk_index')::int AS ui, (a->>'en_index')::int AS ei
    FROM jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) a
    WHERE (a->>'uk_index') ~ '^-?\\d+$' AND (a->>'en_index') ~ '^-?\\d+$'
  ), upd AS (
    UPDATE private.synonym_sense_fit_v1 f SET
      status = 'done',
      fit = CASE WHEN ans.ui BETWEEN 0 AND cardinality(f.tr_uk) - 1 AND ans.ei BETWEEN 0 AND cardinality(f.tr_en) - 1
                 THEN 'match' ELSE 'no_match' END,
      chosen_uk = CASE WHEN ans.ui BETWEEN 0 AND cardinality(f.tr_uk) - 1 THEN f.tr_uk[ans.ui + 1] END,
      chosen_en = CASE WHEN ans.ei BETWEEN 0 AND cardinality(f.tr_en) - 1 THEN f.tr_en[ans.ei + 1] END,
      model = p_model, prompt_version = p_prompt_version, decided_at = now(),
      lease_token = NULL, lease_until = NULL, last_error = NULL
    FROM ans
    WHERE f.fit_key = ans.k AND f.lease_token = p_lease_token AND f.status = 'processing'
      AND ans.ui >= -1 AND ans.ei >= -1 AND ans.ui < cardinality(f.tr_uk) AND ans.ei < cardinality(f.tr_en)
    RETURNING f.*
  ), ev AS (
    INSERT INTO private.synonym_sense_fit_events_v1 (fit_key, event, after_row)
    SELECT u.fit_key, 'decided', to_jsonb(u) FROM upd u RETURNING fit_key
  )
  SELECT count(*), array_agg(fit_key) INTO v_done, v_keys FROM ev;

  UPDATE private.synonym_sense_fit_v1 SET status = CASE WHEN attempts >= 3 THEN 'failed' ELSE 'queued' END,
    lease_token = NULL, lease_until = NULL, last_error = 'no valid answer'
  WHERE lease_token = p_lease_token AND status = 'processing';
  GET DIAGNOSTICS v_back = ROW_COUNT;

  IF v_keys IS NOT NULL THEN
    FOR r IN SELECT DISTINCT p.source_entity_type a_t, p.source_entity_id a_i, p.target_entity_type b_t, p.target_entity_id b_i
             FROM public.synonym_pair_v1 p
             WHERE p.status = 'done' AND (p.verification_evidence->>'source_fit_key' = ANY (v_keys)
                                          OR p.verification_evidence->>'target_fit_key' = ANY (v_keys))
    LOOP
      PERFORM public.d10_synonym_publish_link_v1(r.a_t, r.a_i, r.b_t, r.b_i);
      v_pub := v_pub + 1;
    END LOOP;
  END IF;
  RETURN jsonb_build_object('ok', true, 'done', v_done, 'back', v_back, 'links_republished', v_pub);
END
$function$
