-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pairs integer, p_calls_per_variant integer
CREATE OR REPLACE FUNCTION public.d10_synonym_shadow_start_v1(p_pairs integer, p_calls_per_variant integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_cfg public.synonym_verifier_config_v1%rowtype; v_used integer; v_run uuid; v_planned integer;
BEGIN
  SELECT * INTO STRICT v_cfg FROM public.synonym_verifier_config_v1 WHERE singleton;
  IF NOT v_cfg.shadow_enabled THEN RETURN jsonb_build_object('ok', false, 'error', 'shadow_disabled'); END IF;
  IF p_pairs IS NULL OR p_pairs < 1 OR p_calls_per_variant IS NULL OR p_calls_per_variant < 1 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'INVALID_PLAN');
  END IF;
  IF jsonb_typeof(v_cfg.shadow_variants) <> 'array' OR jsonb_array_length(v_cfg.shadow_variants) = 0 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'no_variants');
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_cfg.shadow_variants) v
             WHERE coalesce(v->>'model', '') !~ '^(gemini-[0-9]+(\\.[0-9]+)?-[a-z0-9.-]+|gpt-[0-9]+(\\.[0-9]+)?(-[a-z0-9.-]+)?)$'
                OR (v ? 'thinking' AND jsonb_typeof(v->'thinking') <> 'null' AND v->>'thinking' NOT IN ('minimal', 'none', 'low', 'medium', 'high'))) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'INVALID_VARIANT');
  END IF;
  v_planned := p_calls_per_variant * jsonb_array_length(v_cfg.shadow_variants);
  PERFORM pg_advisory_xact_lock(20261102, 9);
  -- D10_synonym_shadow_v3: one shadow run at a time (a run that started less than 5 min ago and has not finished);
  -- otherwise two runs pick the same pairs and pay for them twice. An older open run is treated as dead.
  IF EXISTS (SELECT 1 FROM private.synonym_shadow_run_v1 WHERE finished_at IS NULL AND started_at > now() - interval '5 minutes') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'shadow_run_in_progress');
  END IF;
  SELECT coalesce(sum(units), 0) INTO v_used FROM private.synonym_ai_extra_budget_v1 WHERE kind = 'shadow' AND reserved_at > now() - interval '24 hours';
  IF v_used + v_planned > v_cfg.daily_shadow_call_limit THEN
    RETURN jsonb_build_object('ok', false, 'error', 'daily_shadow_limit', 'used_24h', v_used, 'planned', v_planned, 'limit', v_cfg.daily_shadow_call_limit);
  END IF;
  INSERT INTO private.synonym_shadow_run_v1 (pairs, planned_calls, variants) VALUES (p_pairs, v_planned, v_cfg.shadow_variants) RETURNING run_id INTO v_run;
  INSERT INTO private.synonym_ai_extra_budget_v1 (kind, units, ref) VALUES ('shadow', v_planned, v_run::text);
  RETURN jsonb_build_object('ok', true, 'run_id', v_run, 'variants', v_cfg.shadow_variants, 'planned_calls', v_planned, 'used_24h', v_used + v_planned);
END
$function$
