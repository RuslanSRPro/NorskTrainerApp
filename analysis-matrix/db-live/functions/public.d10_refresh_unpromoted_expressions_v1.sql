-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_refresh_unpromoted_expressions_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- C-1114-17: called at the end of d10_promote_gray_pos_clones_v1 (every orchestrator pass). An expression item that
-- the promotion left at the gate (not_promoted) and whose catalog row exists: after a COMPLETE check the catalog row
-- gets the level and the evidence of this analysis (rank 3 = usage_verified, below = candidate); the catalog trigger
-- copies them to the expression's card and the stars follow. Incomplete check: nothing changes, reported as "check
-- incomplete". Not touched when another item of this job promoted the same expression. Each item is handled once.
DECLARE
  v record;
  v_rank integer;
  v_ev jsonb;
  v_action text;
  v_lowered integer := 0;
  v_incomplete integer := 0;
BEGIN
  FOR v IN
    SELECT i.id, i.expression_id, i.result_summary
    FROM public.lexeme_processing_items i
    JOIN public.expression_catalog e ON e.id = i.expression_id
    WHERE i.job_id = p_job_id AND i.expression_id IS NOT NULL
      AND i.current_stage = 'admission_gate'
      AND i.result_summary->>'promotion_status' = 'not_promoted'
      AND NOT (i.result_summary ? 'card_action_version')
    FOR UPDATE OF i SKIP LOCKED
  LOOP
    CONTINUE WHEN EXISTS (SELECT 1 FROM public.lexeme_processing_items o
      WHERE o.job_id = p_job_id AND o.expression_id = v.expression_id AND o.id <> v.id
        AND o.result_summary->>'promotion_status' = 'expression_promoted');
    v_rank := CASE WHEN coalesce(v.result_summary->>'best_evidence_rank', '') ~ '^[0-9]+$'
                   THEN (v.result_summary->>'best_evidence_rank')::integer ELSE 0 END;
    IF private.d10_item_checks_complete_v1(v.id) THEN
      SELECT jsonb_object_agg(sc.source, jsonb_build_object(
               'status', sc.status, 'quality', sc.quality, 'found', sc.found,
               'registered_entry', sc.registered_entry, 'whole_unit_match', sc.whole_unit_match,
               'component_match', sc.component_match, 'usage_match', sc.usage_match,
               'authoritative_relations', coalesce(sc.authoritative_relations, '[]'::jsonb),
               'evidence', sc.evidence))
        INTO v_ev
      FROM public.lexeme_source_checks sc
      WHERE sc.item_id = v.id AND sc.status IN ('done', 'partial');
      UPDATE public.expression_catalog e SET
        verification_status = CASE WHEN v_rank >= 3 THEN 'usage_verified' ELSE 'candidate' END,
        verification_tier = CASE WHEN v_rank >= 3 THEN 'usage_evidence' WHEN v_rank = 2 THEN 'component_match'
                                 ELSE 'ai_candidate' END,
        verification_evidence = coalesce(v_ev, e.verification_evidence),
        last_verification_run = 'd10-expression-fresh-level-v1',
        updated_at = now()
      WHERE e.id = v.expression_id;
      v_action := CASE WHEN v_rank = 0 THEN 'not_found_anywhere' ELSE 'level_from_fresh_evidence' END;
      v_lowered := v_lowered + 1;
    ELSE
      v_action := 'check_incomplete';
      v_incomplete := v_incomplete + 1;
    END IF;
    UPDATE public.lexeme_processing_items i SET
      result_summary = coalesce(i.result_summary, '{}'::jsonb) || jsonb_build_object(
        'card_action', v_action, 'card_evidence_rank', v_rank,
        'card_not_found_anywhere', v_action = 'not_found_anywhere',
        'card_check_incomplete', v_action = 'check_incomplete',
        'card_action_version', 'd10_expression_fresh_level_v1'),
      updated_at = now()
    WHERE i.id = v.id;
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'level_from_fresh_evidence', v_lowered, 'check_incomplete', v_incomplete);
END
$function$
