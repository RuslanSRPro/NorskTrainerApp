-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_frequency_enqueue_job_v1(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_n integer := 0; v_m integer := 0;
BEGIN
  IF p_job_id IS NULL THEN RETURN 0; END IF;
  INSERT INTO private.d10_frequency_queue_v1 (lexeme_id, job_id)
  SELECT DISTINCT i.lexeme_id, p_job_id FROM public.lexeme_processing_items i
  JOIN public.lexemes l ON l.id = i.lexeme_id AND coalesce(l.is_learning_lexeme, true)
  WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM private.d10_entity_frequency_v1 f WHERE f.lexeme_id = i.lexeme_id)
  ON CONFLICT (lexeme_id) WHERE lexeme_id IS NOT NULL DO UPDATE SET job_id = excluded.job_id,
    status = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 'pending' ELSE private.d10_frequency_queue_v1.status END,
    attempts = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 0 ELSE private.d10_frequency_queue_v1.attempts END;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  INSERT INTO private.d10_frequency_queue_v1 (expression_id, job_id)
  SELECT DISTINCT x.expression_id, p_job_id FROM (
    SELECT i.expression_id FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id AND i.expression_id IS NOT NULL
    UNION SELECT fi.expression_id FROM private.d10_job_family_injections_v1 fi WHERE fi.job_id = p_job_id) x
  WHERE NOT EXISTS (SELECT 1 FROM private.d10_entity_frequency_v1 f WHERE f.expression_id = x.expression_id)
  ON CONFLICT (expression_id) WHERE expression_id IS NOT NULL DO UPDATE SET job_id = excluded.job_id,
    status = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 'pending' ELSE private.d10_frequency_queue_v1.status END,
    attempts = CASE WHEN private.d10_frequency_queue_v1.status = 'failed' THEN 0 ELSE private.d10_frequency_queue_v1.attempts END;
  GET DIAGNOSTICS v_m = ROW_COUNT;
  RETURN v_n + v_m;
END $function$
