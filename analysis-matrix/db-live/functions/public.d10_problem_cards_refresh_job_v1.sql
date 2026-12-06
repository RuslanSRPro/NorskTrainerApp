-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_problem_cards_refresh_job_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
 SET statement_timeout TO '20s'
AS $function$
DECLARE
  v_ids uuid[];
  v_page uuid[];
  v_i integer;
  v_n integer := 0;
  v_k integer;
BEGIN
  IF p_job_id IS NULL THEN RAISE EXCEPTION 'INVALID_JOB_ID'; END IF;
  -- C-1123-29 card identity: hide proven duplicates / unconfirmed POS cards of this job, restore broken ones
  BEGIN
    PERFORM public.d10_card_identity_job_sweep_v1(p_job_id);
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'C-1123-29 card identity sweep failed for job %: %', p_job_id, SQLERRM;
  END;
  -- same lock as private.d10_problem_cards_refresh_step_v1: never two writers of the cache at once
  IF NOT pg_try_advisory_xact_lock(hashtextextended('d10_problem_cards_refresh_v1', 1111)) THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'refresh step running, the cron step catches up');
  END IF;

  SELECT coalesce(array_agg(q.c), '{}') INTO v_ids FROM (
    SELECT DISTINCT coalesce(i.lexeme_id, e.lexeme_id) AS c
    FROM public.lexeme_processing_items i
    LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
    WHERE i.job_id = p_job_id AND coalesce(i.lexeme_id, e.lexeme_id) IS NOT NULL
    LIMIT 1000) q;
  IF cardinality(v_ids) = 0 THEN
    RETURN jsonb_build_object('ok', true, 'cards', 0, 'problems_written', 0);
  END IF;

  FOR v_i IN 0 .. (cardinality(v_ids) - 1) / 50 LOOP
    v_page := v_ids[v_i * 50 + 1 : v_i * 50 + 50];
    -- D10_problem_cards_write_changed_v1: write only rows that changed (was: delete + insert all)
    v_k := private.d10_problem_cards_apply_v1(v_page);
    v_n := v_n + v_k;
  END LOOP;

  RETURN jsonb_build_object('ok', true, 'cards', cardinality(v_ids), 'problems_written', v_n);
END
$function$
