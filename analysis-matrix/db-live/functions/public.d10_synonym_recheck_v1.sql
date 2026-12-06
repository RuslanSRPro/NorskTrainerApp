-- live definition (pg_get_functiondef), overloads: 1

-- args: p_words text[], p_version_like text, p_decision text, p_max integer, p_apply boolean, p_expect integer
CREATE OR REPLACE FUNCTION public.d10_synonym_recheck_v1(p_words text[] DEFAULT NULL::text[], p_version_like text DEFAULT NULL::text, p_decision text DEFAULT NULL::text, p_max integer DEFAULT 20, p_apply boolean DEFAULT false, p_expect integer DEFAULT NULL::integer)
 RETURNS TABLE(part text, name text, info jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_cfg public.synonym_verifier_config_v1%ROWTYPE; v_n integer; v_calls integer; v_used integer; v_version text;
BEGIN
  IF p_words IS NULL AND p_version_like IS NULL AND p_decision IS NULL THEN
    RAISE EXCEPTION 'STOP: give at least one filter: p_words, p_version_like or p_decision';
  END IF;
  SELECT * INTO v_cfg FROM public.synonym_verifier_config_v1 WHERE singleton;
  v_version := public.d10_synonym_verifier_version_v1();
  CREATE TEMP TABLE IF NOT EXISTS d10_recheck_pick(id uuid, src text, tgt text, decision text, version text, published boolean, why text) ON COMMIT DROP;
  TRUNCATE d10_recheck_pick;
  WITH chosen AS (
    SELECT p.id, p.verification_evidence->>'relation_key' AS rk FROM public.synonym_pair_v1 p
    WHERE p.status = 'done' AND p.verifier_version LIKE 'ai:%'
      AND (p_words IS NULL OR lower(p.snapshot->'source'->>'lemma') = ANY (SELECT lower(w) FROM unnest(p_words) w)
                           OR lower(p.snapshot->'target'->>'lemma') = ANY (SELECT lower(w) FROM unnest(p_words) w))
      AND (p_version_like IS NULL OR p.verifier_version LIKE p_version_like)
      AND (p_decision IS NULL OR p.decision = p_decision)
  )
  INSERT INTO d10_recheck_pick
  SELECT p.id, p.snapshot->'source'->>'lemma', p.snapshot->'target'->>'lemma', p.decision, p.verifier_version, p.published,
    CASE WHEN p.id IN (SELECT id FROM chosen) THEN 'chosen' ELSE 'same_content' END
  FROM public.synonym_pair_v1 p
  WHERE p.status = 'done' AND p.verifier_version LIKE 'ai:%'
    AND (p.id IN (SELECT id FROM chosen)
      -- pairs with the same relation content would hand the old answer back without AI: they go too
      OR (p.verification_evidence->>'relation_key' IS NOT NULL AND p.verification_evidence->>'relation_key' IN (SELECT rk FROM chosen WHERE rk IS NOT NULL)
          AND p.verifier_version = v_version));
  SELECT count(*) INTO v_n FROM d10_recheck_pick;
  v_calls := ceil(v_n::numeric / greatest(v_cfg.pairs_per_call, 1));
  SELECT count(*) INTO v_used FROM private.synonym_ai_budget_v1 WHERE reserved_at > now() - interval '24 hours';
  RETURN QUERY SELECT '01_summary'::text, 'filter'::text, jsonb_build_object(
    'apply', p_apply, 'words', to_jsonb(p_words), 'version_like', p_version_like, 'decision', p_decision,
    'pairs', v_n, 'of_them_same_content', (SELECT count(*) FROM d10_recheck_pick k WHERE k.why = 'same_content'),
    'published_now', (SELECT count(*) FROM d10_recheck_pick k WHERE k.published), 'max', p_max,
    'ai_calls_relation_about', v_calls, 'cost_usd_about', round(v_n * 0.0006, 3),
    'model', v_cfg.model || '@' || coalesce(v_cfg.verifier_thinking, 'default'), 'version_after', v_version,
    'daily_pair_limit', v_cfg.daily_ai_pair_limit, 'used_24h_about', v_used);
  RETURN QUERY SELECT '02_pair'::text, k.src || ' -> ' || k.tgt, jsonb_build_object('pair_id', k.id, 'decision', k.decision,
    'version', k.version, 'published', k.published, 'why', k.why)
  FROM d10_recheck_pick k ORDER BY 2;
  IF NOT p_apply THEN RETURN; END IF;
  IF v_n > coalesce(p_max, 0) THEN RAISE EXCEPTION 'STOP: % pairs, more than p_max = %', v_n, p_max; END IF;
  IF p_expect IS DISTINCT FROM v_n THEN
    RAISE EXCEPTION 'STOP: % pairs chosen, p_expect = % (run the dry run again and pass its number)', v_n, p_expect;
  END IF;
  UPDATE public.synonym_pair_v1 p
  SET status = 'queued',
      history = p.history || jsonb_build_array(jsonb_build_object('status', p.status, 'decision', p.decision, 'confidence', p.confidence,
        'verifier_version', p.verifier_version, 'verified_at', p.verified_at, 'published', p.published,
        'verification_evidence', p.verification_evidence, 'superseded_at', now(), 'superseded_by', 'd10_synonym_recheck_v1')),
      decision = NULL, confidence = NULL, verification_evidence = '{}'::jsonb, verifier_version = NULL, verified_at = NULL,
      attempts = 0, next_attempt_at = NULL, last_error = NULL, lease_token = NULL, lease_until = NULL, updated_at = now()
  FROM d10_recheck_pick k WHERE p.id = k.id AND p.status = 'done';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN QUERY SELECT '03_applied'::text, 'summary'::text, jsonb_build_object('queued', v_n,
    'next', 'SELECT public.d10_synonym_bm_call_edge_v1(''synonym-verifier'', ''{}''::jsonb);');
END
$function$
