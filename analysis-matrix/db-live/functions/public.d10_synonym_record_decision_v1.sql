-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pair_id uuid, p_lease_token uuid, p_snapshot_hash text, p_decision text, p_confidence numeric, p_evidence jsonb, p_verifier_version text
CREATE OR REPLACE FUNCTION public.d10_synonym_record_decision_v1(p_pair_id uuid, p_lease_token uuid, p_snapshot_hash text, p_decision text, p_confidence numeric, p_evidence jsonb, p_verifier_version text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_n integer;
  v_p record; v_senses jsonb; v_res jsonb; v_ev jsonb := coalesce(p_evidence, '{}'::jsonb);
BEGIN
  -- D10_synonym_stable_v1 (02.11.2026): one_way_synonym; v10 contract check; relation_key / decided_content_key stored
  IF p_decision IS NULL OR p_decision NOT IN ('verified_synonym','contextual_synonym','near_synonym','one_way_synonym',
       'related','rejected','needs_manual_review') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'INVALID_DECISION');
  END IF;
  -- D10_synonym_stable_v1: a v10 decision must come from the v10 verifier (relation only; translation fit by keys)
  -- D10_synonym_v12_v1: a v12 decision must come from the v12 verifier
  IF p_verifier_version LIKE 'ai:synonym_pair_v12:%' AND coalesce(p_evidence->>'contract', '') <> 'v12' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'OLD_VERIFIER_FOR_V12', 'applied', false, 'stale', true);
  END IF;
  -- D10_synonym_r13_v1: an r13 version needs an r13 answer, an r12 version an r12 answer (old edge function or old lease)
  IF p_verifier_version LIKE 'ai:synonym_pair_v12:%' AND (p_verifier_version LIKE '%:r13') <> (coalesce(p_evidence->>'rules', '') = 'rules_v13') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'RULES_MISMATCH', 'applied', false, 'stale', true);
  END IF;
  IF p_verifier_version LIKE 'ai:synonym_pair_v10:%' AND coalesce(p_evidence->>'contract', '') <> 'v10' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'OLD_VERIFIER_FOR_V10', 'applied', false, 'stale', true);
  END IF;
  -- D10_synonym_stable_v2 (02.11.2026): every decision stores the stable ids of its two senses
  -- (private.synonym_pair_senses_v1: card + article + path + definition number); the AND rule of publication
  -- compares only the reverse pair with the SAME two senses. A v10 verified decision requests the translation fit
  -- for both senses by these ids, so one sense always has one evaluation, from whichever side it is described.
  SELECT p.snapshot, p.source_entity_type, p.source_entity_id, p.target_entity_type, p.target_entity_id, p.target_article_key INTO v_p
  FROM public.synonym_pair_v1 p
  WHERE p.id = p_pair_id AND p.status = 'processing' AND p.lease_token = p_lease_token
    AND p.snapshot_hash IS NOT DISTINCT FROM p_snapshot_hash;
  IF FOUND THEN
    v_senses := private.synonym_pair_senses_v1(v_p.snapshot, v_p.source_entity_type, v_p.source_entity_id,
      v_p.target_entity_type, v_p.target_entity_id, v_p.target_article_key, p_evidence->>'matched_text');
    v_ev := v_ev - 'source_fit_key' - 'target_fit_key' - 'source_sense_key' - 'target_sense_key' - 'fit_missing'
      || jsonb_strip_nulls(jsonb_build_object('source_sense_key', v_senses->>'source_sense_key',
                                              'target_sense_key', v_senses->>'target_sense_key'));
    -- D10_synonym_v12_v1: v12 requests the translation fit for clean AND contextual decisions, on ALL dictionary
    -- translations of the card (every Lexin variant; AI only where Lexin has none) - no new translations
    IF (p_decision = 'verified_synonym' AND p_verifier_version LIKE 'ai:synonym_pair_v10:%')
       OR (p_decision IN ('verified_synonym', 'contextual_synonym') AND p_verifier_version LIKE 'ai:synonym_pair_v12:%') THEN
      IF v_senses->>'source_sense_key' IS NOT NULL AND v_senses->>'target_sense_key' IS NOT NULL THEN
        v_res := public.d10_synonym_fit_request_v1(jsonb_build_array(
          jsonb_build_object('ref', 's', 'all_translations', p_verifier_version LIKE 'ai:synonym_pair_v12:%', 'entity_type', v_p.source_entity_type, 'entity_id', v_p.source_entity_id,
            'sense_key', v_senses->>'source_sense_key', 'sense_text', v_senses->>'source_sense_text',
            'contexts', coalesce(v_p.snapshot->'source'->'sense_context'->'group_definitions', '[]'::jsonb)),
          jsonb_build_object('ref', 't', 'all_translations', p_verifier_version LIKE 'ai:synonym_pair_v12:%', 'entity_type', v_p.target_entity_type, 'entity_id', v_p.target_entity_id,
            'sense_key', v_senses->>'target_sense_key', 'sense_text', v_senses->>'target_sense_text',
            'contexts', jsonb_build_array(v_senses->>'target_sense_text'))));
        v_ev := v_ev || jsonb_strip_nulls(jsonb_build_object('source_fit_key', v_res->0->>'fit_key', 'target_fit_key', v_res->1->>'fit_key'));
      ELSE
        v_ev := v_ev || jsonb_build_object('fit_missing', 'sense_text_missing');
      END IF;
    END IF;
  END IF;
  UPDATE public.synonym_pair_v1
  SET status = 'done', force_recheck=false, decision = p_decision,
      confidence = least(greatest(coalesce(p_confidence, 0), 0), 1),
      verification_evidence = v_ev
        || jsonb_build_object('snapshot_hash', p_snapshot_hash, 'dry_run', true,
             'relation_key', private.synonym_relation_key_v1(snapshot, target_entity_id, target_article_key),
             'decided_content_key', public.d10_synonym_pair_content_key_v1(snapshot, target_entity_id, target_article_key)),
      verifier_version = p_verifier_version, verified_at = now(), published = false,
      lease_token = NULL, lease_until = NULL, last_error = NULL, updated_at = now()
  WHERE id = p_pair_id AND status = 'processing' AND lease_token = p_lease_token
    AND snapshot_hash IS NOT DISTINCT FROM p_snapshot_hash;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  -- D10 29.10.2026 (agreed, v2): waiting pairs with the same content get it too
  IF v_n = 1 THEN PERFORM public.d10_synonym_copy_decisions_v1(p_verifier_version); END IF;
  RETURN jsonb_build_object('ok', true, 'applied', v_n = 1, 'stale', v_n = 0);
END
$function$
