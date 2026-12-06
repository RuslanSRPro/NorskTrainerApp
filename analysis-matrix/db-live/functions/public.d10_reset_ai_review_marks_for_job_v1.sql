-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_reset_ai_review_marks_for_job_v1(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_started timestamptz;
  v_n integer := 0;
BEGIN
  IF p_job_id IS NULL THEN RAISE EXCEPTION 'INVALID_JOB_ID'; END IF;
  SELECT j.created_at INTO v_started FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF v_started IS NULL THEN RETURN 0; END IF;

  WITH gone AS (
    DELETE FROM private.d10_ai_review_rejections_v1 rr
    WHERE rr.recorded_at < v_started
      AND rr.lexeme_id IN (SELECT DISTINCT i.lexeme_id FROM public.lexeme_processing_items i
                           WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL)
    RETURNING rr.*
  ), saved AS (
    INSERT INTO private.d10_ai_review_rejection_history_v1 (lexeme_id, row_data, reset_job_id)
    SELECT g.lexeme_id, to_jsonb(g), p_job_id FROM gone g
    RETURNING 1
  )
  SELECT count(*) INTO v_n FROM saved;
  RETURN v_n;
END;
$function$
