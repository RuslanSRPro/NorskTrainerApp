-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.d10_synonym_lease_pairs_v1(p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cfg public.synonym_verifier_config_v1%rowtype;
  v_used integer;
  v_live integer;
  v_budget integer;
  v_rows jsonb;
  v_free integer;
BEGIN
  -- D10_synonym_budget_v1 (02.11.2026, agreed): the daily AI limit counts only pairs that really go to the AI and
  -- do not come from a text analysis. Not counted: a pair whose relation answer is reused (v10 'prior', no AI call)
  -- and a pair of a candidate collected by a text analysis in the last 24 h (candidate evidence 'analysis_at').
  -- Such pairs are leased also when the limit is used up.
  SELECT * INTO STRICT v_cfg FROM public.synonym_verifier_config_v1 WHERE singleton;
  IF NOT v_cfg.enabled THEN RETURN jsonb_build_object('ok', true, 'pairs', '[]'::jsonb, 'reason', 'disabled'); END IF;
  PERFORM pg_advisory_xact_lock(20261028, 3);
  -- Reserve budget at lease time. A crash or a failed log cannot erase a paid attempt.
  SELECT (SELECT count(*) FROM private.synonym_ai_budget_v1 WHERE reserved_at>now()-interval '24 hours')
   + (SELECT coalesce(sum(pairs),0) FROM public.synonym_verifier_calls_v1
      WHERE created_at>now()-interval '24 hours'
      AND created_at<(SELECT started_at FROM private.synonym_ai_budget_epoch_v1 WHERE singleton))
   INTO v_used;
  v_live:=0;
  UPDATE public.synonym_pair_v1 SET status='failed',last_error='lease_attempts_exhausted',
   lease_token=NULL,lease_until=NULL,updated_at=now()
  WHERE status='processing' AND lease_until<=now() AND attempts>=v_cfg.max_attempts;

 UPDATE public.synonym_pair_v1 p SET status='needs_manual_review',rule_reason='standard_enrichment_not_ready',
 lease_token=NULL,lease_until=NULL,updated_at=now()
 WHERE p.status IN ('queued','retry_wait') AND
 (NOT private.synonym_card_ready_v1(p.source_entity_type,p.source_entity_id)
 OR NOT private.synonym_card_ready_v1(p.target_entity_type,p.target_entity_id));
  PERFORM public.d10_synonym_copy_decisions_v1(public.d10_synonym_verifier_version_v1());
  v_budget := greatest(v_cfg.daily_ai_pair_limit - v_used - v_live, 0);

  -- D10 29.10.2026 (agreed, v2): a pair with the same content as a pair that
  -- is already decided gets that decision without AI (copied_from); of several
  -- waiting pairs with the same content only ONE goes to the AI.
  -- v3: decisions are copied only from the CURRENT verifier (model) or the rule

 UPDATE public.synonym_pair_v1 p SET status='needs_manual_review',rule_reason='standard_enrichment_not_ready',
 lease_token=NULL,lease_until=NULL,updated_at=now()
 WHERE p.status IN ('queued','retry_wait') AND
 (NOT private.synonym_card_ready_v1(p.source_entity_type,p.source_entity_id)
 OR NOT private.synonym_card_ready_v1(p.target_entity_type,p.target_entity_id));
  PERFORM public.d10_synonym_copy_decisions_v1(public.d10_synonym_verifier_version_v1());
  WITH due AS (
    SELECT p.id, p.status, p.created_at, public.d10_synonym_pair_content_key_v1(p.snapshot, p.target_entity_id, p.target_article_key) AS k,
      (EXISTS (SELECT 1 FROM public.synonym_candidate_queue c WHERE c.id = p.candidate_id
                 AND (c.verification_evidence->>'analysis_at')::timestamptz > now() - interval '24 hours')
       OR EXISTS (SELECT 1 FROM public.synonym_pair_v1 d
                  WHERE d.decision IS NOT NULL AND d.verifier_version = public.d10_synonym_verifier_version_v1()
                    AND d.verification_evidence->>'contract' IN ('v10', 'v12')
                    AND jsonb_typeof(d.verification_evidence->'substitution_forward') = 'boolean'
                    AND jsonb_typeof(d.verification_evidence->'substitution_reverse') = 'boolean'
                    AND jsonb_typeof(d.verification_evidence->'same_construction') = 'boolean'
                    AND d.verification_evidence->>'relation_key'
                        = private.synonym_relation_key_v1(p.snapshot, p.target_entity_id, p.target_article_key))) AS free
    FROM public.synonym_pair_v1 p
    WHERE p.status = 'queued'
       OR (p.status = 'retry_wait' AND coalesce(p.next_attempt_at, now()) <= now())
       OR (p.status = 'processing' AND p.lease_until <= now())
  ), one_per_content AS (
    SELECT DISTINCT ON (d.k) d.id, d.status, d.created_at, d.free FROM due d
    WHERE NOT EXISTS (SELECT 1 FROM public.synonym_pair_v1 o
      WHERE o.status = 'processing' AND o.lease_until > now()
        AND public.d10_synonym_pair_content_key_v1(o.snapshot, o.target_entity_id, o.target_article_key) = d.k)
    ORDER BY d.k, (d.status = 'queued') DESC, d.created_at
  ), ranked AS (
    SELECT c.id, c.status, c.created_at, c.free,
      row_number() OVER (PARTITION BY c.free ORDER BY (c.status = 'queued') DESC, c.created_at) AS rn
    FROM one_per_content c
  ), picked AS (
    SELECT p.id FROM public.synonym_pair_v1 p JOIN ranked c ON c.id = p.id
    WHERE c.free OR c.rn <= v_budget
    ORDER BY (c.status = 'queued') DESC, c.created_at
    LIMIT least(greatest(coalesce(p_limit, v_cfg.pairs_per_call), 1), v_cfg.pairs_per_call)
    FOR UPDATE OF p SKIP LOCKED
  ), upd AS (
    UPDATE public.synonym_pair_v1 p
    SET status = 'processing', lease_token = gen_random_uuid(),
        lease_until = now() + make_interval(secs => v_cfg.lease_seconds),
        attempts = p.attempts + 1, updated_at = now()
    FROM picked WHERE p.id = picked.id
    RETURNING p.id, p.lease_token, p.snapshot, p.snapshot_hash, p.attempts, p.candidate_id, p.target_article_key,
      public.d10_synonym_pair_content_key_v1(p.snapshot, p.target_entity_id, p.target_article_key) AS content_key,
      private.synonym_relation_key_v1(p.snapshot, p.target_entity_id, p.target_article_key) AS relation_key
  )
  -- D10_synonym_stable_v1 (02.11.2026): 'prior' = the relation answer already given by the CURRENT verifier for
  -- the same relation content (same senses / definitions; translations and examples do not count). The verifier
  -- reuses it instead of asking the AI again; only the translation fit is (re)evaluated.
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'lease_token', u.lease_token, 'snapshot', u.snapshot,
    'snapshot_hash', u.snapshot_hash, 'attempts', u.attempts, 'content_key', u.content_key, 'relation_key', u.relation_key,
    -- D10_synonym_v12_v1: v12 sees the target senses grouped by article sense (labels not selectable)
    'target_groups', CASE WHEN v_cfg.verifier_contract = 'v12' AND u.target_article_key ~ '^[0-9]+$'
      THEN private.synonym_target_sense_groups_v1(u.target_article_key::bigint, u.snapshot->'target'->'definitions_nb') END,
    'prior', (SELECT d.verification_evidence || jsonb_build_object('confidence', d.confidence, 'prior_pair_id', d.id)
              FROM public.synonym_pair_v1 d
              WHERE d.decision IS NOT NULL AND d.verifier_version = public.d10_synonym_verifier_version_v1()
                AND d.verification_evidence->>'relation_key' = u.relation_key
                AND d.verification_evidence->>'contract' IN ('v10', 'v12')
              ORDER BY d.verified_at DESC NULLS LAST LIMIT 1),
    'budget_free', (EXISTS (SELECT 1 FROM public.synonym_candidate_queue c WHERE c.id = u.candidate_id
                              AND (c.verification_evidence->>'analysis_at')::timestamptz > now() - interval '24 hours')
       OR EXISTS (SELECT 1 FROM public.synonym_pair_v1 d
                  WHERE d.decision IS NOT NULL AND d.verifier_version = public.d10_synonym_verifier_version_v1()
                    AND d.verification_evidence->>'contract' IN ('v10', 'v12')
                    AND jsonb_typeof(d.verification_evidence->'substitution_forward') = 'boolean'
                    AND jsonb_typeof(d.verification_evidence->'substitution_reverse') = 'boolean'
                    AND jsonb_typeof(d.verification_evidence->'same_construction') = 'boolean'
                    AND d.verification_evidence->>'relation_key' = u.relation_key)))), '[]'::jsonb) INTO v_rows FROM upd u;
  -- reserve only pairs that will really ask the AI and are not from a text analysis
  INSERT INTO private.synonym_ai_budget_v1(pair_id,lease_token,model)
  SELECT (r->>'id')::uuid,(r->>'lease_token')::uuid,v_cfg.model FROM jsonb_array_elements(v_rows) r
  WHERE NOT (r->>'budget_free')::boolean;
  GET DIAGNOSTICS v_free = ROW_COUNT;
  v_free := jsonb_array_length(v_rows) - v_free;
  IF jsonb_array_length(v_rows) = 0 AND v_budget = 0 THEN
    RETURN jsonb_build_object('ok', true, 'pairs', '[]'::jsonb, 'reason', 'daily_limit', 'used_24h', v_used);
  END IF;
  RETURN jsonb_build_object('ok', true, 'pairs', v_rows, 'budget_free', v_free,
    'budget_left', v_budget - (jsonb_array_length(v_rows) - v_free),
    'used_24h', v_used, 'model', v_cfg.model, 'verifier_version', public.d10_synonym_verifier_version_v1(),
    'contract', v_cfg.verifier_contract, 'thinking', v_cfg.verifier_thinking,
    -- D10_synonym_r13_v1: rules of the check (r12 | r13)
    'rules', v_cfg.verifier_rules);
END
$function$
