-- live definition (pg_get_functiondef), overloads: 1

-- args: p_planned_calls integer, p_model text
CREATE OR REPLACE FUNCTION public.d10_synonym_eval_start_v3(p_planned_calls integer, p_model text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_cfg public.synonym_verifier_config_v1%rowtype; v_used integer; v_run uuid; v_model text;
BEGIN
  SELECT * INTO STRICT v_cfg FROM public.synonym_verifier_config_v1 WHERE singleton;
  v_model := coalesce(nullif(btrim(p_model), ''), v_cfg.model);
  IF v_model IS NULL OR length(v_model) > 60 OR (v_model !~ '^gemini-[0-9]+(\\.[0-9]+)?-[a-z0-9.-]+$' AND v_model !~ '^gpt-[0-9]+(\\.[0-9]+)?(-[a-z0-9.-]+)?$') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'INVALID_MODEL', 'model', p_model);
  END IF;
  PERFORM pg_advisory_xact_lock(20261102, 8);
  SELECT coalesce(sum(units), 0) INTO v_used FROM private.synonym_ai_extra_budget_v1 WHERE kind = 'eval' AND reserved_at > now() - interval '24 hours';
  IF p_planned_calls IS NULL OR p_planned_calls < 1 THEN RETURN jsonb_build_object('ok', false, 'error', 'INVALID_PLAN'); END IF;
  IF v_used + p_planned_calls > v_cfg.daily_eval_call_limit THEN
    RETURN jsonb_build_object('ok', false, 'error', 'daily_eval_limit', 'used_24h', v_used, 'limit', v_cfg.daily_eval_call_limit);
  END IF;
  INSERT INTO private.synonym_eval_run_v1 (planned_calls, model) VALUES (p_planned_calls, v_model) RETURNING run_id INTO v_run;
  INSERT INTO private.synonym_ai_extra_budget_v1 (kind, units, ref) VALUES ('eval', p_planned_calls, v_run::text);
  RETURN jsonb_build_object('ok', true, 'run_id', v_run, 'model', v_model, 'used_24h', v_used + p_planned_calls);
END
$function$
