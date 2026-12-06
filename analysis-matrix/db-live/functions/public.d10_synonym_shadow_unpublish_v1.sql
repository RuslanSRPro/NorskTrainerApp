-- live definition (pg_get_functiondef), overloads: 1

-- args: p_apply boolean
CREATE OR REPLACE FUNCTION public.d10_synonym_shadow_unpublish_v1(p_apply boolean)
 RETURNS TABLE(part text, name text, info jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_before integer; v_n integer := 0;
BEGIN
  SELECT count(*) INTO v_before FROM public.synonym_pair_v1 WHERE published;
  CREATE TEMP TABLE IF NOT EXISTS d10_unpub_pick(id uuid, src text, tgt text, decision text, rule_class text, model_class text, answer jsonb) ON COMMIT DROP;
  TRUNCATE d10_unpub_pick;
  INSERT INTO d10_unpub_pick
  SELECT p.id, p.snapshot->'source'->>'lemma', p.snapshot->'target'->>'lemma', p.decision, s.rule_class, s.model_class, s.answer
  FROM public.synonym_pair_v1 p
  JOIN LATERAL (SELECT r.* FROM private.synonym_shadow_result_v1 r
    WHERE r.pair_id = p.id AND r.stage = 'relation' AND r.variant = 'gpt-6-luna@medium'
      AND r.snapshot_hash IS NOT DISTINCT FROM p.snapshot_hash
    ORDER BY r.created_at DESC LIMIT 1) s ON true
  WHERE p.published AND p.status = 'done' AND s.rule_class IS DISTINCT FROM 'verified_synonym';
  RETURN QUERY SELECT '01_before'::text, 'published_pairs_total'::text, jsonb_build_object('n', v_before, 'apply', p_apply);
  RETURN QUERY SELECT '02_unpublish', k.src || ' -> ' || k.tgt, jsonb_build_object('pair_id', k.id, 'production', k.decision,
    'shadow_rules', k.rule_class, 'added', k.answer->>'added_component', 'difference', left(k.answer->>'meaning_difference', 160),
    'reason', left(k.answer->>'reason', 160)) FROM d10_unpub_pick k;
  IF p_apply THEN
    UPDATE public.synonym_pair_v1 p
    SET status = 'needs_manual_review', rule_reason = 'd10_cleanup_shadow_v12',
        history = p.history || jsonb_build_array(jsonb_build_object('status', p.status, 'decision', p.decision, 'published', p.published,
          'verifier_version', p.verifier_version, 'verified_at', p.verified_at, 'confidence', p.confidence,
          'verification_evidence', p.verification_evidence, 'snapshot_hash', p.snapshot_hash, 'superseded_at', now(),
          'superseded_by', 'd10_synonym_shadow_unpublish_v1')),
        verification_evidence = p.verification_evidence || jsonb_build_object('cleanup_v12', jsonb_build_object('at', now(),
          'shadow_variant', 'gpt-6-luna@medium', 'shadow_rule_class', k.rule_class, 'shadow_model_class', k.model_class,
          'shadow_reason', left(k.answer->>'reason', 300), 'shadow_difference', left(k.answer->>'meaning_difference', 300))),
        updated_at = now()
    FROM d10_unpub_pick k WHERE p.id = k.id;
    GET DIAGNOSTICS v_n = ROW_COUNT;
  END IF;
  RETURN QUERY SELECT '03_after', 'summary', jsonb_build_object('taken_off', v_n,
    'published_pairs_total', (SELECT count(*) FROM public.synonym_pair_v1 WHERE published),
    'published_not_shadow_checked', (SELECT count(*) FROM public.synonym_pair_v1 q WHERE q.published AND NOT EXISTS (
       SELECT 1 FROM private.synonym_shadow_result_v1 r WHERE r.pair_id = q.id AND r.stage = 'relation' AND r.variant = 'gpt-6-luna@medium'
         AND r.snapshot_hash IS NOT DISTINCT FROM q.snapshot_hash)),
    'published_without_article', (SELECT count(*) FROM public.synonym_pair_v1 q WHERE q.published AND q.target_article_key !~ '^[0-9]+$'));
END
$function$
