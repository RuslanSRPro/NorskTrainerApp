-- live definition (pg_get_functiondef), overloads: 1

-- args: p_keys text[], p_limit integer
CREATE OR REPLACE FUNCTION public.d10_synonym_fit_lease_v1(p_keys text[], p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_token uuid := gen_random_uuid(); v_rows jsonb; v_cfg public.synonym_verifier_config_v1%rowtype; v_left integer;
BEGIN
  -- the same switch and model as the pair verifier
  SELECT * INTO STRICT v_cfg FROM public.synonym_verifier_config_v1 WHERE singleton;
  IF NOT v_cfg.enabled THEN RETURN jsonb_build_object('ok', true, 'rows', '[]'::jsonb, 'reason', 'disabled'); END IF;
  -- D10_synonym_eval_v1 (02.11.2026, agreed): own daily limit for translation-fit AI checks (rows leased in 24 h)
  PERFORM pg_advisory_xact_lock(20261102, 7);
  v_left := v_cfg.daily_ai_fit_limit - coalesce((SELECT sum(b.units) FROM private.synonym_ai_extra_budget_v1 b
              WHERE b.kind = 'fit' AND b.reserved_at > now() - interval '24 hours'), 0);
  IF v_left <= 0 THEN RETURN jsonb_build_object('ok', true, 'rows', '[]'::jsonb, 'reason', 'daily_fit_limit'); END IF;
  UPDATE private.synonym_sense_fit_v1 SET status = 'failed', last_error = coalesce(last_error, 'lease_attempts_exhausted'),
    lease_token = NULL, lease_until = NULL
  WHERE status = 'processing' AND lease_until <= now() AND attempts >= 3;
  WITH picked AS (
    SELECT f.fit_key FROM private.synonym_sense_fit_v1 f
    WHERE (f.status = 'queued' OR (f.status = 'processing' AND f.lease_until <= now()))
      AND (p_keys IS NULL OR f.fit_key = ANY (p_keys))
    ORDER BY f.created_at, f.fit_key
    LIMIT least(greatest(coalesce(p_limit, 20), 1), 40, v_left)
    FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE private.synonym_sense_fit_v1 f SET status = 'processing', lease_token = v_token,
      lease_until = now() + interval '180 seconds', attempts = f.attempts + 1
    FROM picked WHERE f.fit_key = picked.fit_key
    RETURNING f.fit_key, f.lemma, f.part_of_speech, f.sense_text, f.contexts, f.tr_uk, f.tr_en
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('fit_key', fit_key, 'lemma', lemma, 'part_of_speech', part_of_speech,
    'sense', sense_text, 'contexts', contexts, 'tr_uk', to_jsonb(tr_uk), 'tr_en', to_jsonb(tr_en)) ORDER BY fit_key), '[]'::jsonb)
  INTO v_rows FROM upd;
  IF jsonb_array_length(v_rows) > 0 THEN
    INSERT INTO private.synonym_ai_extra_budget_v1(kind, units, ref) VALUES ('fit', jsonb_array_length(v_rows), v_token::text);
  END IF;
  RETURN jsonb_build_object('ok', true, 'fit_budget_left', v_left - jsonb_array_length(v_rows), 'lease_token', CASE WHEN jsonb_array_length(v_rows) > 0 THEN v_token END, 'rows', v_rows,
    'model', v_cfg.model, 'contract', v_cfg.verifier_contract, 'thinking', v_cfg.verifier_thinking);
END
$function$
