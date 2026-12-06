-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_offset integer
CREATE OR REPLACE FUNCTION public.refresh_verified_job_expression_root_page_v1(p_job_id uuid, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_root_id uuid;
  v_has_more boolean;
  v_roots uuid[];
BEGIN
  IF p_job_id IS NULL OR p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION 'invalid root refresh page arguments';
  END IF;
  -- D10_root_page_and_syn_index_v1: the sorted root list once per call (was: built twice)
  SELECT coalesce(array_agg(roots.root_lexeme_id ORDER BY roots.root_lexeme_id), '{}'::uuid[]) INTO v_roots
  FROM (
    SELECT DISTINCT b.root_lexeme_id
    FROM public.lexeme_processing_items i
    JOIN private.lexeme360_expression_roots_v1 b
      ON b.expression_id = i.expression_id
    WHERE i.job_id = p_job_id
      AND i.result_summary->>'promotion_status' = 'expression_promoted'
  ) roots;
  v_root_id := v_roots[p_offset + 1];

  IF v_root_id IS NOT NULL THEN
    PERFORM private.refresh_lexeme360_lexeme_v2(v_root_id);
  END IF;

  v_has_more := cardinality(v_roots) > p_offset + 1;

  RETURN jsonb_build_object('ok', true, 'job_id', p_job_id,
    'root_id', v_root_id, 'next_offset', p_offset + 1,
    'has_more', v_has_more);
END;
$function$
