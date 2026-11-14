-- 20261114120000_d10_synonym_collect_stage1_v1.sql
-- D10 14.11.2026, C-1114-04 (задача в два этапа; решение пользователя 14.11: синонимы — только от пунктов этапа 1, оба
-- уровня: слова — Bokmålsordboka (d10_synonym_bm_collect_job_v1, без изменений), выражения — NAOB (эта функция)).
-- d10_synonym_collect_job_v1: выражения семейства 360, добавленные на этапе 2 (private.d10_job_family_injections_v1),
-- не дают кандидатов синонимов и не «гасят» свои прежние кандидаты из других задач (шаг retire их пропускает).
-- Остальное без изменений.

CREATE OR REPLACE FUNCTION public.d10_synonym_collect_job_v1(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_version text;
  v_run uuid:=gen_random_uuid();
  v_depth integer;
  v_count integer;
BEGIN
  SELECT pipeline_version INTO STRICT v_version FROM public.synonym_pipeline_config WHERE singleton;
  SELECT CASE WHEN j.input_type = 'synonym_candidate' THEN 1 ELSE 0 END INTO v_depth
  FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF v_depth IS NULL THEN RETURN 0; END IF;

  WITH src AS (
    SELECT DISTINCT ON (i.expression_id, g.id)
      i.id AS item_id, i.expression_id, g.id AS gloss_id, g.naob_slug, g.anchor_id,
      g.gloss_text, g.context_label, g.normalized_key
    FROM public.lexeme_processing_items i
    JOIN public.naob_expression_glosses g
      ON g.normalized_key = lower(btrim(regexp_replace(coalesce(i.normalized_lemma, ''), '\s+', ' ', 'g')))
     AND g.gloss_type = 'direct' AND g.gloss_text IS NOT NULL
    WHERE i.job_id = p_job_id AND i.match_type = 'expression' AND i.expression_id IS NOT NULL
      -- C-1114-04 (decided 14.11): synonyms only from the stage-1 items; the family 360 expressions added in
      -- stage 2 give no synonym candidates (depth 1)
      AND NOT EXISTS(SELECT 1 FROM private.d10_job_family_injections_v1 fi
        WHERE fi.job_id = i.job_id AND fi.expression_id = i.expression_id)
      AND EXISTS(SELECT 1 FROM private.d10_job_enrichment_item_state_v1 checked
        WHERE checked.job_id=i.job_id AND checked.item_id=i.id AND checked.chain='naob_synonyms' AND checked.status='done')
    ORDER BY i.expression_id, g.id, i.id
  ), ins AS (
    INSERT INTO public.synonym_candidate_queue AS c (
      last_seen_collection, gloss_id, pipeline_version, source_entity_type, source_entity_id,
      source_sense_anchor, naob_slug, naob_gloss, context_label,
      target_text, target_kind, origin_depth, stage1_status,
      synonym_group_key, root_synonym_lemma, source_job_id, source_item_id, dispatch_status,
      verification_evidence)
    SELECT v_run, s.gloss_id, v_version, 'expression', s.expression_id,
      s.anchor_id, s.naob_slug, s.gloss_text, s.context_label,
      t.term, CASE WHEN t.term ~ ' ' THEN 'expression' ELSE 'lexeme' END, v_depth,
      CASE WHEN t.term ~ ' ' THEN 'awaiting_target_resolution' ELSE 'candidate' END,
      s.naob_slug || '#' || coalesce(s.anchor_id, ''), s.normalized_key, p_job_id, s.item_id,
      CASE WHEN v_depth > 0 THEN 'deferred_depth' ELSE 'pending' END,
      jsonb_build_object('collected_by', 'd10_synonym_collect_job_v1', 'gloss_part', t.ord,
        'pos_policy', 'not_guessed_verifier_decides')
    FROM src s CROSS JOIN LATERAL public.d10_synonym_gloss_terms_v1(s.gloss_text, s.normalized_key) t
    ON CONFLICT (gloss_id, lower(btrim(target_text)), pipeline_version) WHERE gloss_id IS NOT NULL
    DO UPDATE SET source_active=true,last_seen_collection=EXCLUDED.last_seen_collection,
      naob_gloss=EXCLUDED.naob_gloss,context_label=EXCLUDED.context_label,
      source_sense_anchor=EXCLUDED.source_sense_anchor,source_job_id=EXCLUDED.source_job_id,source_item_id=EXCLUDED.source_item_id,
      origin_depth=least(c.origin_depth,EXCLUDED.origin_depth),
      dispatch_status=CASE WHEN NOT c.source_active OR (c.dispatch_status='deferred_depth' AND EXCLUDED.origin_depth=0)
        THEN EXCLUDED.dispatch_status ELSE c.dispatch_status END,updated_at=now()
    RETURNING 1
  )
  SELECT count(*)::integer INTO v_count FROM ins;
  -- Retire disappeared terms only after successful source extraction; never on a network failure.
  UPDATE public.synonym_candidate_queue c SET source_active=false,updated_at=now()
  WHERE c.source_entity_type='expression' AND c.gloss_id IS NOT NULL AND c.pipeline_version=v_version
    AND coalesce(c.source_sense_anchor,'') NOT LIKE 'sib:%' AND c.last_seen_collection IS DISTINCT FROM v_run AND c.source_active
    AND EXISTS(SELECT 1 FROM public.lexeme_processing_items i JOIN private.d10_job_enrichment_item_state_v1 s
      ON s.job_id=i.job_id AND s.item_id=i.id AND s.chain='naob_synonyms' AND s.status IN ('done','no_data')
      WHERE i.job_id=p_job_id AND i.expression_id=c.source_entity_id
        -- C-1114-04: a family expression of stage 2 was not collected here, so its earlier candidates stay active
        AND NOT EXISTS(SELECT 1 FROM private.d10_job_family_injections_v1 fi
          WHERE fi.job_id = i.job_id AND fi.expression_id = i.expression_id));
  INSERT INTO private.synonym_collection_state_v1(entity_type,entity_id,job_id,status,reason)
  SELECT 'expression',i.expression_id,p_job_id,
    CASE WHEN bool_or(s.status IN ('done','no_data')) THEN 'complete'
         WHEN bool_or(s.status='failed') THEN 'error' ELSE 'waiting' END,
    CASE WHEN bool_or(s.status IN ('done','no_data')) THEN
      CASE WHEN EXISTS(SELECT 1 FROM public.synonym_candidate_queue c WHERE c.source_entity_type='expression'
        AND c.source_entity_id=i.expression_id AND c.source_active) THEN 'candidates_collected' ELSE 'no_candidates_in_source' END
      ELSE 'source_extraction_incomplete' END
  FROM public.lexeme_processing_items i LEFT JOIN private.d10_job_enrichment_item_state_v1 s
    ON s.job_id=i.job_id AND s.item_id=i.id AND s.chain='naob_synonyms'
  WHERE i.job_id=p_job_id AND i.expression_id IS NOT NULL GROUP BY i.expression_id
  ON CONFLICT(entity_type,entity_id) DO UPDATE SET job_id=EXCLUDED.job_id,status=EXCLUDED.status,
    reason=EXCLUDED.reason,checked_at=now();
  RETURN v_count;
END
$function$;
