-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_job_id uuid, p_reason text
CREATE OR REPLACE FUNCTION public.d10_retire_refused_ai_content_v1(p_lexeme_id uuid, p_job_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_tr integer := 0; v_ex integer := 0;
BEGIN
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'INTERNAL_SERVICE_AUTH_REQUIRED';
  END IF;
  IF p_lexeme_id IS NULL OR p_reason NOT IN ('NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN') THEN
    RAISE EXCEPTION 'C120106_REASON_NOT_ALLOWED: %', p_reason;
  END IF;
  WITH gone AS (
    DELETE FROM public.entity_translations t
    WHERE t.lexeme_id = p_lexeme_id AND lower(coalesce(t.source, '')) = 'ai_fallback'
    RETURNING to_jsonb(t) AS r)
  INSERT INTO private.d10_retired_ai_content_v1(lexeme_id, job_id, reason, kind, row_data)
  SELECT p_lexeme_id, p_job_id, p_reason, 'translation', r FROM gone;
  GET DIAGNOSTICS v_tr = ROW_COUNT;
  WITH gone AS (
    DELETE FROM public.entity_examples x
    WHERE x.lexeme_id = p_lexeme_id AND lower(coalesce(x.source, '')) = 'ai_fallback'
    RETURNING to_jsonb(x) AS r)
  INSERT INTO private.d10_retired_ai_content_v1(lexeme_id, job_id, reason, kind, row_data)
  SELECT p_lexeme_id, p_job_id, p_reason, 'example', r FROM gone;
  GET DIAGNOSTICS v_ex = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'translations_retired', v_tr, 'examples_retired', v_ex);
END $function$
