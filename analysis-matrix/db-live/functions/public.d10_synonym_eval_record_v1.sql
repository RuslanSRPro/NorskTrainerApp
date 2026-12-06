-- live definition (pg_get_functiondef), overloads: 1

-- args: p_run uuid, p_rows jsonb, p_summary jsonb
CREATE OR REPLACE FUNCTION public.d10_synonym_eval_record_v1(p_run uuid, p_rows jsonb, p_summary jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE n integer;
BEGIN
  INSERT INTO private.synonym_eval_result_v1 (run_id, case_id, pair_id, stage, prompt_version, answer, final, guard)
  SELECT p_run, r->>'case_id', nullif(r->>'pair_id', '')::uuid, r->>'stage', r->>'prompt_version', r->'answer', r->>'final', r->>'guard'
  FROM jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) r;
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE private.synonym_eval_run_v1 SET finished_at = now(), summary = p_summary WHERE run_id = p_run;
  RETURN jsonb_build_object('ok', true, 'rows', n);
END
$function$
