-- live definition (pg_get_functiondef), overloads: 1

-- args: p_gloss_id uuid
CREATE OR REPLACE FUNCTION public.d10_synonym_publish_siblings_v1(p_gloss_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_version text;
  r record;
  v_id uuid;
  v_new integer := 0;
BEGIN
  IF p_gloss_id IS NULL OR NOT public.d10_synonym_publication_on_v1() THEN
    RETURN jsonb_build_object('ok', false, 'skipped', true);
  END IF;
  SELECT pipeline_version INTO v_version FROM public.synonym_pipeline_config WHERE singleton;

  -- published synonyms of this gloss item (from the head word, not from earlier sibling candidates)
  FOR r IN
    WITH t AS (
      SELECT DISTINCT ON (p.target_entity_type, p.target_entity_id)
             p.target_entity_type tt, p.target_entity_id ti, p.id pair_id, c.gloss_id, c.bm_gloss_id,
             c.naob_gloss AS item_text, c.root_synonym_lemma AS head_lemma,
             public.d10_synonym_target_sense_v1(p.verification_evidence, p.snapshot) AS sense,
             p.snapshot->'target'->>'article_id' AS article_id
      FROM public.synonym_pair_v1 p
      JOIN public.synonym_candidate_queue c ON c.id = p.candidate_id
      WHERE coalesce(c.gloss_id, c.bm_gloss_id) = p_gloss_id
        AND coalesce(c.source_sense_anchor, '') NOT LIKE 'sib:%'
        AND c.source_active AND p.status = 'done' AND p.decision IN ('verified_synonym', 'contextual_synonym')
      ORDER BY p.target_entity_type, p.target_entity_id, p.verified_at DESC
    )
    SELECT a.*, b.tt AS b_tt, b.ti AS b_ti, b.pair_id AS b_pair,
           public.d10_synonym_entity_lemma_v1(b.tt, b.ti) AS b_lemma
    FROM t a JOIN t b ON a.ti::text < b.ti::text
    WHERE public.d10_synonym_entity_lemma_v1(a.tt, a.ti) IS NOT NULL
      AND public.d10_synonym_entity_lemma_v1(b.tt, b.ti) IS NOT NULL
      -- already linked by the verifier: nothing to do
      AND NOT EXISTS (SELECT 1 FROM public.authoritative_semantic_relations v
                      WHERE v.relation_type = 'synonym' AND v.source = 'synonym-verifier'
                        AND v.source_entity_type = a.tt AND v.source_entity_id = a.ti
                        AND v.target_entity_type = b.tt AND v.target_entity_id = b.ti)
  LOOP
    v_id := NULL;
    INSERT INTO public.synonym_candidate_queue (
      gloss_id, bm_gloss_id, pipeline_version, source_entity_type, source_entity_id,
      source_sense_anchor, naob_slug, naob_gloss, target_text, target_kind, origin_depth, stage1_status,
      synonym_group_key, root_synonym_lemma, dispatch_status, enrichment_done_at, target_entity_ids,
      verification_evidence)
    VALUES (r.gloss_id, r.bm_gloss_id,
      -- own version per source: the unique (gloss, target, version) of the head word is not touched
      v_version || ':sib:' || r.ti::text, r.tt, r.ti,
      'sib:' || p_gloss_id::text, 'sibling', coalesce(nullif(r.sense, ''), r.item_text),
      r.b_lemma, r.b_tt, 0, 'waiting_enrichment',
      'sib:' || p_gloss_id::text, r.head_lemma, 'skipped_ready', now(),
      jsonb_build_array(jsonb_build_object('entity_type', r.b_tt, 'id', r.b_ti)),
      jsonb_build_object('collected_by', 'd10_synonym_siblings_v2', 'gloss_key', p_gloss_id,
        'item_text', r.item_text, 'parent_pairs', jsonb_build_array(r.pair_id, r.b_pair),
        'source_article_id', r.article_id))
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN
      UPDATE public.synonym_candidate_queue SET source_active=true,
        naob_gloss=coalesce(nullif(r.sense,''),r.item_text),
        verification_evidence=verification_evidence || jsonb_build_object('parent_pairs',jsonb_build_array(r.pair_id,r.b_pair)),
        updated_at=now()
      WHERE coalesce(gloss_id,bm_gloss_id)=p_gloss_id AND source_entity_type=r.tt AND source_entity_id=r.ti
        AND target_kind=r.b_tt AND lower(btrim(target_text))=lower(btrim(r.b_lemma))
        AND source_sense_anchor LIKE 'sib:%' AND (NOT source_active OR naob_gloss IS DISTINCT FROM coalesce(nullif(r.sense,''),r.item_text))
      RETURNING id INTO v_id;
    END IF;
    IF v_id IS NOT NULL THEN
      v_new := v_new + 1;
      BEGIN
        PERFORM public.d10_synonym_prepare_candidate_v1(v_id, false);
      EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'd10_synonym_publish_siblings_v1: prepare % failed: %', v_id, SQLERRM;
      END;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'gloss_id', p_gloss_id, 'candidates_written', v_new,
    'links_written', 0, 'links_removed', 0);
END
$function$
