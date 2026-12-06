-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.d10_synonym_nuance_lease_v1(p_limit integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_cfg public.synonym_verifier_config_v1%ROWTYPE; v_used integer; v_token uuid := gen_random_uuid(); v_items jsonb;
BEGIN
  SELECT * INTO v_cfg FROM public.synonym_verifier_config_v1 WHERE singleton;
  IF NOT coalesce(v_cfg.nuance_enabled, false) THEN RETURN jsonb_build_object('items', '[]'::jsonb, 'reason', 'disabled'); END IF;
  SELECT count(*) INTO v_used FROM public.synonym_verifier_calls_v1 WHERE reason LIKE '%nuance%' AND reason NOT LIKE 'eval%'
    AND created_at > now() - interval '24 hours';
  IF v_used >= v_cfg.daily_nuance_call_limit THEN
    RETURN jsonb_build_object('items', '[]'::jsonb, 'reason', 'daily_limit', 'used_24h', v_used, 'limit', v_cfg.daily_nuance_call_limit);
  END IF;
  WITH cand AS (
    SELECT p.id, p.snapshot_hash FROM public.synonym_pair_v1 p
    LEFT JOIN private.synonym_nuance_v1 n ON n.pair_id = p.id
    WHERE p.published AND p.decision = 'contextual_synonym' AND p.snapshot_hash IS NOT NULL
      AND coalesce(p.verification_evidence->>'matched_text', '') <> ''
      AND (n.pair_id IS NULL
        OR (n.status = 'done' AND n.snapshot_hash IS DISTINCT FROM p.snapshot_hash)
        OR (n.status = 'leased' AND n.lease_until < now()))
    ORDER BY p.verified_at NULLS LAST, p.id
    LIMIT greatest(1, least(coalesce(p_limit, 20), 20))
  ), up AS (
    INSERT INTO private.synonym_nuance_v1 AS n (pair_id, status, snapshot_hash, lease_token, lease_until, attempts)
    SELECT id, 'leased', snapshot_hash, v_token, now() + interval '5 minutes', 1 FROM cand
    ON CONFLICT (pair_id) DO UPDATE SET status = 'leased', lease_token = v_token, lease_until = now() + interval '5 minutes',
      attempts = n.attempts + 1,
      -- the old label (other content) goes to history before the pair is asked again
      history = CASE WHEN n.status = 'done' THEN n.history || jsonb_build_array(jsonb_build_object('snapshot_hash', n.snapshot_hash,
        'kind', n.kind, 'register_source', n.register_source, 'register_target', n.register_target, 'model', n.model,
        'prompt_version', n.prompt_version, 'decided_at', n.decided_at)) ELSE n.history END,
      snapshot_hash = EXCLUDED.snapshot_hash, kind = NULL, register_source = NULL, register_target = NULL, decided_at = NULL
    WHERE n.status = 'done' OR n.lease_until < now()
    RETURNING n.pair_id
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'pair_id', p.id, 'snapshot_hash', p.snapshot_hash,
    'source_lemma', p.snapshot->'source'->>'lemma', 'source_pos', p.snapshot->'source'->>'part_of_speech',
    'source_meaning', coalesce(nullif(p.snapshot->'source'->>'definition_nb', ''), p.snapshot->'source'->'sense_context'->>'focus_gloss'),
    'target_lemma', p.snapshot->'target'->>'lemma', 'target_pos', p.snapshot->'target'->>'part_of_speech',
    'target_meaning', p.verification_evidence->>'matched_text', 'example_nb', p.verification_evidence->>'example_nb')
    ORDER BY p.id), '[]'::jsonb) INTO v_items
  FROM up JOIN public.synonym_pair_v1 p ON p.id = up.pair_id;
  RETURN jsonb_build_object('items', v_items, 'lease_token', v_token, 'model', v_cfg.model, 'thinking', v_cfg.verifier_thinking,
    'reason', CASE WHEN jsonb_array_length(v_items) = 0 THEN 'nothing_queued' END);
END
$function$
