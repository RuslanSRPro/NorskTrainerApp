-- live definition (pg_get_functiondef), overloads: 1

-- args: p_run uuid, p_rows jsonb, p_summary jsonb
CREATE OR REPLACE FUNCTION public.d10_synonym_shadow_record_v1(p_run uuid, p_rows jsonb, p_summary jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE n integer;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM private.synonym_shadow_run_v1 WHERE run_id = p_run AND finished_at IS NULL) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'RUN_NOT_OPEN');
  END IF;
  INSERT INTO private.synonym_shadow_result_v1 (run_id, pair_id, snapshot_hash, variant, model, thinking, stage, prompt_version,
    rules_version, model_class, rule_class, guard, fit, answer, prod_decision, prod_published)
  SELECT p_run, (r->>'pair_id')::uuid, r->>'snapshot_hash', r->>'variant', r->>'model', r->>'thinking', r->>'stage', r->>'prompt_version',
    p_summary->>'rules', r->>'model_class', r->>'rule_class', r->>'guard', r->>'fit', r->'answer', p.decision, p.published
  FROM jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) r
  JOIN public.synonym_pair_v1 p ON p.id = (r->>'pair_id')::uuid
  WHERE r->>'stage' IN ('relation', 'fit_source', 'fit_target');
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE private.synonym_shadow_run_v1 SET finished_at = now(), summary = p_summary WHERE run_id = p_run;
  RETURN jsonb_build_object('ok', true, 'rows', n);
END
$function$
