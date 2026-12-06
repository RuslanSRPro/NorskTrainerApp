-- live definition (pg_get_functiondef), overloads: 1

-- args: p_rows jsonb
CREATE OR REPLACE FUNCTION public.d10_log_pipeline_steps_v1(p_rows jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  n integer;
BEGIN
  IF p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' THEN
    RETURN 0;
  END IF;
  INSERT INTO private.d10_pipeline_step_log_v1 (
    job_id, tick_id, step_no, started_at, duration_ms, stage, step, classification, processed, result)
  SELECT (r->>'job_id')::uuid, (r->>'tick_id')::uuid, (r->>'step_no')::integer,
    (r->>'started_at')::timestamptz, greatest(0, (r->>'duration_ms')::integer),
    r->>'stage', r->>'step', r->>'classification',
    CASE WHEN r->>'processed' ~ '^-?\\d+$' THEN (r->>'processed')::integer END,
    coalesce(r->'result', '{}'::jsonb)
  FROM jsonb_array_elements(p_rows) r
  WHERE r->>'job_id' IS NOT NULL AND r->>'tick_id' IS NOT NULL;
  GET DIAGNOSTICS n = ROW_COUNT;
  -- retention: 14 days, a bounded number of rows per call
  DELETE FROM private.d10_pipeline_step_log_v1
  WHERE id IN (SELECT id FROM private.d10_pipeline_step_log_v1
               WHERE started_at < now() - interval '14 days' LIMIT 500);
  RETURN n;
END;
$function$
