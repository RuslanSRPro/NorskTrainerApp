-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_root_lexeme_id uuid, p_article_id bigint, p_ok boolean, p_detail jsonb
CREATE OR REPLACE FUNCTION public.d10_family_dictionary_record_v1(p_job_id uuid, p_root_lexeme_id uuid, p_article_id bigint, p_ok boolean, p_detail jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_row private.d10_family_dictionary_runs_v1;
BEGIN
  IF p_root_lexeme_id IS NULL OR p_article_id IS NULL OR p_ok IS NULL THEN
    RAISE EXCEPTION 'INVALID_FAMILY_DICTIONARY_RECORD';
  END IF;
  INSERT INTO private.d10_family_dictionary_runs_v1 AS d
    (root_lexeme_id, article_id, status, attempts, last_job_id, detail)
  VALUES (p_root_lexeme_id, p_article_id, CASE WHEN p_ok THEN 'done' ELSE 'retry' END, 1, p_job_id,
    coalesce(p_detail, '{}'::jsonb))
  ON CONFLICT (root_lexeme_id, article_id) DO UPDATE
    -- C-1113-11: a new analysis starts its attempts again (attempts of older jobs do not count)
    SET attempts = CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 1 ELSE d.attempts + 1 END,
        status = CASE WHEN p_ok THEN 'done'
          WHEN (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 1 ELSE d.attempts + 1 END) >= 3 THEN 'failed'
          ELSE 'retry' END,
        last_job_id = p_job_id, detail = coalesce(p_detail, '{}'::jsonb), updated_at = now()
  RETURNING * INTO v_row;
  RETURN jsonb_build_object('ok', true, 'status', v_row.status, 'attempts', v_row.attempts);
END;
$function$
