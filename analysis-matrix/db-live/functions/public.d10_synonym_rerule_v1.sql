-- live definition (pg_get_functiondef), overloads: 1

-- args: p_apply boolean, p_expect integer
CREATE OR REPLACE FUNCTION public.d10_synonym_rerule_v1(p_apply boolean DEFAULT false, p_expect integer DEFAULT NULL::integer)
 RETURNS TABLE(part text, name text, info jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_rules text; v_rules_tag text; v_version text; v_n integer; v_fit integer := 0; r record; v_senses jsonb; v_res jsonb;
BEGIN
  SELECT verifier_rules INTO v_rules FROM public.synonym_verifier_config_v1 WHERE singleton;
  v_rules_tag := CASE v_rules WHEN 'r13' THEN 'rules_v13' ELSE 'rules_v12' END;
  v_version := public.d10_synonym_verifier_version_v1();
  CREATE TEMP TABLE IF NOT EXISTS d10_rerule_pick(id uuid, src text, tgt text, old_decision text, new_decision text,
    old_rules text, published boolean, kind text) ON COMMIT DROP;
  TRUNCATE d10_rerule_pick;
  INSERT INTO d10_rerule_pick
  SELECT p.id, p.snapshot->'source'->>'lemma', p.snapshot->'target'->>'lemma', p.decision, c.cls,
    coalesce(p.verification_evidence->>'rules', 'rules_v12'), p.published,
    CASE WHEN c.cls IS NULL THEN 'needs_ai'
         WHEN c.cls = p.decision THEN 'same'
         WHEN coalesce(p.verification_evidence->>'rules', 'rules_v12') = v_rules_tag THEN 'mismatch'
         ELSE 'change' END
  FROM public.synonym_pair_v1 p
  CROSS JOIN LATERAL (SELECT private.synonym_rule_class_v1(p.verification_evidence, v_rules) AS cls) c
  WHERE p.status = 'done' AND p.verifier_version LIKE 'ai:synonym_pair_v12:%' AND p.verification_evidence->>'contract' = 'v12';
  SELECT count(*) INTO v_n FROM d10_rerule_pick k WHERE k.kind = 'change';
  RETURN QUERY SELECT '01_summary'::text, 'rules ' || v_rules, jsonb_build_object(
    'apply', p_apply, 'v12_decisions', (SELECT count(*) FROM d10_rerule_pick),
    'same', (SELECT count(*) FROM d10_rerule_pick k WHERE k.kind = 'same'),
    'would_change', v_n,
    'mismatch_same_rules_never_changed', (SELECT count(*) FROM d10_rerule_pick k WHERE k.kind = 'mismatch'),
    'needs_ai_answer_missing', (SELECT count(*) FROM d10_rerule_pick k WHERE k.kind = 'needs_ai'),
    'older_decisions_need_ai', (SELECT count(*) FROM public.synonym_pair_v1 q WHERE q.status = 'done' AND q.verifier_version LIKE 'ai:%'
       AND q.verifier_version NOT LIKE 'ai:synonym_pair_v12:%'),
    'transitions', (SELECT coalesce(jsonb_object_agg(t, n), '{}'::jsonb) FROM (SELECT k.old_decision || ' -> ' || k.new_decision AS t, count(*) AS n
       FROM d10_rerule_pick k WHERE k.kind = 'change' GROUP BY 1) x));
  RETURN QUERY SELECT CASE k.kind WHEN 'change' THEN '02_change' ELSE '03_mismatch' END, k.src || ' -> ' || k.tgt,
    jsonb_build_object('pair_id', k.id, 'now', k.old_decision, 'new', k.new_decision, 'decided_under', k.old_rules, 'published', k.published)
  FROM d10_rerule_pick k WHERE k.kind IN ('change', 'mismatch') ORDER BY 1, 2;
  IF NOT p_apply THEN RETURN; END IF;
  IF p_expect IS DISTINCT FROM v_n THEN
    RAISE EXCEPTION 'STOP: % pairs would change, p_expect = % (run the dry run again and pass its number)', v_n, p_expect;
  END IF;
  FOR r IN SELECT p.*, k.new_decision FROM public.synonym_pair_v1 p JOIN d10_rerule_pick k ON k.id = p.id WHERE k.kind = 'change' FOR UPDATE OF p LOOP
    UPDATE public.synonym_pair_v1 p
    SET decision = r.new_decision,
        history = p.history || jsonb_build_array(jsonb_build_object('status', p.status, 'decision', p.decision, 'published', p.published,
          'verifier_version', p.verifier_version, 'verified_at', p.verified_at, 'rule_class', p.verification_evidence->'rule_class',
          'rules', p.verification_evidence->'rules', 'superseded_at', now(), 'superseded_by', 'd10_synonym_rerule_v1')),
        -- additional_restriction as the edge function stores it under these rules (publication of a clean pair reads it)
        verification_evidence = p.verification_evidence || jsonb_build_object('rule_class', r.new_decision, 'rules', v_rules_tag,
          'additional_restriction', (p.verification_evidence->'v11_answer'->'additional_restriction' = 'true'::jsonb)
            OR (coalesce(p.verification_evidence->'v11_answer'->>'added_component', 'none') <> 'none'
                AND NOT (v_rules = 'r13' AND p.verification_evidence->'v11_answer'->>'register_kind' = 'colloquial'
                         AND p.verification_evidence->'v11_answer'->>'added_component' IN ('none', 'register'))),
          'rerule', jsonb_build_object('at', now(), 'from', p.decision, 'from_rules', coalesce(p.verification_evidence->>'rules', 'rules_v12'))),
        verifier_version = CASE WHEN v_version LIKE 'ai:synonym_pair_v12:%' THEN v_version ELSE p.verifier_version END,
        updated_at = now()
    WHERE p.id = r.id;
    -- a pair that becomes clean or contextual needs both translation fits (as d10_synonym_record_decision_v1 asks them)
    IF r.new_decision IN ('verified_synonym', 'contextual_synonym')
       AND (r.verification_evidence->>'source_fit_key' IS NULL OR r.verification_evidence->>'target_fit_key' IS NULL) THEN
      v_senses := private.synonym_pair_senses_v1(r.snapshot, r.source_entity_type, r.source_entity_id,
        r.target_entity_type, r.target_entity_id, r.target_article_key, r.verification_evidence->>'matched_text');
      IF v_senses->>'source_sense_key' IS NOT NULL AND v_senses->>'target_sense_key' IS NOT NULL THEN
        v_res := public.d10_synonym_fit_request_v1(jsonb_build_array(
          jsonb_build_object('ref', 's', 'all_translations', true, 'entity_type', r.source_entity_type, 'entity_id', r.source_entity_id,
            'sense_key', v_senses->>'source_sense_key', 'sense_text', v_senses->>'source_sense_text',
            'contexts', coalesce(r.snapshot->'source'->'sense_context'->'group_definitions', '[]'::jsonb)),
          jsonb_build_object('ref', 't', 'all_translations', true, 'entity_type', r.target_entity_type, 'entity_id', r.target_entity_id,
            'sense_key', v_senses->>'target_sense_key', 'sense_text', v_senses->>'target_sense_text',
            'contexts', jsonb_build_array(v_senses->>'target_sense_text'))));
        UPDATE public.synonym_pair_v1 p SET verification_evidence = p.verification_evidence
          || jsonb_strip_nulls(jsonb_build_object('source_sense_key', v_senses->>'source_sense_key', 'target_sense_key', v_senses->>'target_sense_key',
               'source_fit_key', v_res->0->>'fit_key', 'target_fit_key', v_res->1->>'fit_key'))
        WHERE p.id = r.id;
        v_fit := v_fit + 1;
      END IF;
    END IF;
  END LOOP;
  RETURN QUERY SELECT '04_applied'::text, 'summary'::text, jsonb_build_object('changed', v_n, 'fits_requested_for', v_fit,
    'published_now', (SELECT count(*) FROM public.synonym_pair_v1 WHERE published));
END
$function$
