-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_root_lexeme_id uuid, p_ok boolean, p_slugs text[], p_detail jsonb
CREATE OR REPLACE FUNCTION public.d10_family_naob_record_v1(p_job_id uuid, p_root_lexeme_id uuid, p_ok boolean, p_slugs text[] DEFAULT '{}'::text[], p_detail jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_row private.d10_family_naob_runs_v1;
  v_partial boolean := p_ok AND coalesce(p_detail->>'status', '') = 'partial';
  v_cap constant integer := 12;
BEGIN
  IF p_root_lexeme_id IS NULL OR p_ok IS NULL THEN RAISE EXCEPTION 'INVALID_FAMILY_NAOB_RECORD'; END IF;
  INSERT INTO private.d10_family_naob_runs_v1 AS d (root_lexeme_id, status, attempts, slugs, last_job_id, detail,
    updated_at, partial_passes)
  VALUES (p_root_lexeme_id, CASE WHEN v_partial THEN 'retry' WHEN p_ok THEN 'done' ELSE 'retry' END,
    CASE WHEN v_partial THEN 0 ELSE 1 END, coalesce(p_slugs, '{}'), p_job_id, coalesce(p_detail, '{}'::jsonb),
    CASE WHEN v_partial THEN now() - interval '3 minutes' ELSE now() END, CASE WHEN v_partial THEN 1 ELSE 0 END)
  -- C-1113-11: a new analysis (other last_job_id) starts attempts and partial passes again
  ON CONFLICT (root_lexeme_id) DO UPDATE
    SET attempts = CASE WHEN v_partial THEN (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.attempts END)
          ELSE (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.attempts END) + 1 END,
        partial_passes = CASE WHEN v_partial THEN (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.partial_passes END) + 1
          WHEN p_ok THEN 0
          ELSE (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.partial_passes END) END,
        status = CASE
          WHEN v_partial AND (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.partial_passes END) + 1 >= v_cap
            THEN 'done'   -- D10_naob_reference_v2: cap
          WHEN v_partial THEN 'retry' WHEN p_ok THEN 'done'
          WHEN (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.attempts END) + 1 >= 3 THEN 'failed'
          ELSE 'retry' END,
        slugs = CASE WHEN p_ok THEN coalesce(p_slugs, '{}') ELSE d.slugs END,
        last_job_id = p_job_id,
        detail = coalesce(p_detail, '{}'::jsonb)
          || CASE WHEN v_partial AND (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.partial_passes END) + 1 >= v_cap
               THEN '{"partial_cap": true}'::jsonb ELSE '{}'::jsonb END,
        -- a partial run is eligible again at once (the 2-minute pause is only after a failure)
        updated_at = CASE WHEN v_partial AND (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.partial_passes END) + 1 < v_cap
          THEN now() - interval '3 minutes' ELSE now() END
  RETURNING * INTO v_row;
  RETURN jsonb_build_object('ok', true, 'status', v_row.status, 'attempts', v_row.attempts, 'partial', v_partial,
    'partial_passes', v_row.partial_passes);
END;
$function$
