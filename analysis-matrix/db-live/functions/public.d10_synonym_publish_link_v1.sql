-- live definition (pg_get_functiondef), overloads: 1

-- args: p_a_type text, p_a_id uuid, p_b_type text, p_b_id uuid
CREATE OR REPLACE FUNCTION public.d10_synonym_publish_link_v1(p_a_type text, p_a_id uuid, p_b_type text, p_b_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_best text;
  v_pairs jsonb;
  v_version text;
  v_a_lemma text := public.d10_synonym_entity_lemma_v1(p_a_type, p_a_id);
  v_b_lemma text := public.d10_synonym_entity_lemma_v1(p_b_type, p_b_id);
BEGIN
  IF NOT public.d10_synonym_publication_on_v1() THEN RETURN 'publication_off'; END IF;
  SELECT -- D10_synonym_link_class_v1: clean only when every published pair is clean
  CASE WHEN bool_and(p.decision = 'verified_synonym') THEN 'verified_synonym' ELSE 'contextual_synonym' END,
         jsonb_agg(jsonb_build_object('pair_id', p.id, 'decision', p.decision, 'confidence', p.confidence,
           'verifier', p.verifier_version, 'reason', p.verification_evidence->>'reason') ORDER BY p.verified_at DESC),
         (array_agg(p.verifier_version ORDER BY p.verified_at DESC))[1]
    INTO v_best, v_pairs, v_version
  FROM public.synonym_pair_v1 p
  WHERE private.synonym_publishable_v1(p)
    AND EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.id=p.candidate_id AND c.source_active)
    AND private.synonym_endpoint_visible_v1(p_a_type,p_a_id)
    AND private.synonym_endpoint_visible_v1(p_b_type,p_b_id)
    AND ((p.source_entity_type = p_a_type AND p.source_entity_id = p_a_id AND p.target_entity_type = p_b_type AND p.target_entity_id = p_b_id)
      OR (p.source_entity_type = p_b_type AND p.source_entity_id = p_b_id AND p.target_entity_type = p_a_type AND p.target_entity_id = p_a_id))
    -- D10_synonym_stable_v3 (02.11.2026): AND per SENSE pair in ONE place (private.synonym_pair_counts_v1),
    -- used for the selection AND for the published flag of each pair (the carousel shows published pairs).
    AND private.synonym_pair_counts_v1(p);

  IF v_pairs IS NULL OR v_a_lemma IS NULL OR v_b_lemma IS NULL THEN
    DELETE FROM public.authoritative_semantic_relations r
    WHERE r.source = 'synonym-verifier' AND r.relation_type = 'synonym'
      AND ((r.source_entity_type = p_a_type AND r.source_entity_id = p_a_id AND r.target_entity_type = p_b_type AND r.target_entity_id = p_b_id)
        OR (r.source_entity_type = p_b_type AND r.source_entity_id = p_b_id AND r.target_entity_type = p_a_type AND r.target_entity_id = p_a_id));
    UPDATE public.synonym_pair_v1 p SET published = false, updated_at = now()
    WHERE p.published AND ((p.source_entity_id = p_a_id AND p.target_entity_id = p_b_id) OR (p.source_entity_id = p_b_id AND p.target_entity_id = p_a_id));
    RETURN 'withdrawn';
  END IF;

  INSERT INTO public.authoritative_semantic_relations AS r (source_entity_type, source_entity_id, relation_type, target_text,
    source, confidence, status, evidence, target_entity_type, target_entity_id, relation_class, recognition_level,
    verification_evidence, verified_at, verifier_version)
  SELECT d.st, d.si, 'synonym', d.tt, 'synonym-verifier',
    CASE WHEN v_best = 'verified_synonym' THEN 'high' ELSE 'medium' END, 'verified',
    jsonb_build_object('published_by', 'd10_synonym_publish_link_v1'), d.tty, d.ti, v_best,
    CASE WHEN v_version LIKE 'rule:%' THEN 'rule' ELSE 'ai_verified' END,
    jsonb_build_object('pairs', v_pairs), now(), v_version
  FROM (VALUES (p_a_type, p_a_id, v_b_lemma, p_b_type, p_b_id), (p_b_type, p_b_id, v_a_lemma, p_a_type, p_a_id)) d(st, si, tt, tty, ti)
  ON CONFLICT (source_entity_type, source_entity_id, relation_type, target_text, source) DO UPDATE SET
    confidence = EXCLUDED.confidence, status = 'verified', target_entity_type = EXCLUDED.target_entity_type,
    target_entity_id = EXCLUDED.target_entity_id, relation_class = EXCLUDED.relation_class,
    recognition_level = EXCLUDED.recognition_level, verification_evidence = EXCLUDED.verification_evidence,
    verified_at = now(), verifier_version = EXCLUDED.verifier_version, updated_at = now();

  UPDATE public.synonym_pair_v1 p SET published = (private.synonym_pair_counts_v1(p)
    AND EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.id=p.candidate_id AND c.source_active)
    AND private.synonym_endpoint_visible_v1(p_a_type,p_a_id)
    AND private.synonym_endpoint_visible_v1(p_b_type,p_b_id)),
    updated_at = now()
  WHERE ((p.source_entity_id = p_a_id AND p.target_entity_id = p_b_id) OR (p.source_entity_id = p_b_id AND p.target_entity_id = p_a_id))
    AND p.published IS DISTINCT FROM (private.synonym_pair_counts_v1(p)
    AND EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.id=p.candidate_id AND c.source_active)
    AND private.synonym_endpoint_visible_v1(p_a_type,p_a_id)
    AND private.synonym_endpoint_visible_v1(p_b_type,p_b_id));
  RETURN 'published';
END
$function$
