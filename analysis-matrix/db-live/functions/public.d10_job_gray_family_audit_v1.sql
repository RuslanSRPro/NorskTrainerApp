-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_item_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_job_gray_family_audit_v1(p_job_id uuid, p_item_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_gray_ids uuid[]; v_gray_count integer; v_blocked_count integer;
  v_function_word_count integer;
  v_clone_gray_ids uuid[]; v_clone_gray_count integer;
BEGIN
  IF p_job_id IS NULL OR p_item_ids IS NULL OR cardinality(p_item_ids)>30
     OR array_position(p_item_ids,NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'INVALID_FAMILY_AUDIT_IDS';
  END IF;
  SELECT coalesce(array_agg(i.id),'{}'::uuid[]) INTO v_gray_ids
  FROM public.lexeme_processing_items i
  JOIN private.d10_job_family_injections_v1 family
    ON family.job_id=i.job_id AND family.item_id=i.id
       AND family.expression_id=i.expression_id
  WHERE i.job_id=p_job_id AND i.id=ANY(p_item_ids)
    AND i.current_stage='admission_gate'
    AND i.result_summary->>'promotion_status'='not_promoted';
  -- D10 gray POS clone: grey cards of this page are not checked for forms.
  SELECT coalesce(array_agg(i.id),'{}'::uuid[]) INTO v_clone_gray_ids
  FROM public.lexeme_processing_items i
  WHERE i.job_id=p_job_id AND i.id=ANY(p_item_ids)
    AND i.result_summary->>'promotion_status'='promoted_gray';
  SELECT count(*) FILTER (WHERE family.item_id IS NOT NULL),
    count(*) FILTER (WHERE family.item_id IS NULL AND NOT fw.is_function_word AND NOT cl.is_clone),
    count(*) FILTER (WHERE family.item_id IS NULL AND fw.is_function_word)
    INTO v_gray_count,v_blocked_count,v_function_word_count
  FROM public.lexeme_processing_items i
  LEFT JOIN private.d10_job_family_injections_v1 family
    ON family.job_id=i.job_id AND family.item_id=i.id
       AND family.expression_id=i.expression_id
  -- Same rule as get_completion_evidence_snapshot_v1 (intentionally_excluded).
  CROSS JOIN LATERAL (SELECT coalesce(
        i.result_summary->>'admission_status'='rejected'
    AND i.result_summary->>'admission_reason' LIKE 'function_word_%'
    AND i.result_summary->'admission_decision'->>'admit'='false'
    AND i.result_summary->'admission_decision'->>'status'='rejected'
    AND i.result_summary->'admission_decision'->>'rule_type'='function_word',
    false) AS is_function_word) fw
  -- D10 gray POS clone: a POS clone left at the gate is a grey candidate, not a block.
  CROSS JOIN LATERAL (SELECT coalesce(
        i.result_summary->>'clone_reason'='multi_pos_evidence_expansion_known_pos',
    false) AS is_clone) cl
  WHERE i.job_id=p_job_id AND i.current_stage='admission_gate'
    AND i.result_summary->>'promotion_status'='not_promoted';
  SELECT count(*) INTO v_clone_gray_count
  FROM public.lexeme_processing_items i
  WHERE i.job_id=p_job_id
    AND i.result_summary->>'clone_reason'='multi_pos_evidence_expansion_known_pos'
    AND (i.result_summary->>'promotion_status'='promoted_gray'
         OR (i.current_stage='admission_gate' AND i.result_summary->>'promotion_status'='not_promoted'));
  RETURN jsonb_build_object('ok',true,'gray_ids',v_gray_ids || v_clone_gray_ids,
    'gray_count',v_gray_count,'blocked_count',v_blocked_count,
    'excluded_function_word_count',v_function_word_count,
    'gray_pos_clone_count',v_clone_gray_count);
END;
$function$
