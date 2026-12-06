-- 20261206220000_d10_c1206_06_job_cards_in_portions_v1.sql  (C-1206-06, decided 06.12.2026, item 5 of the list)
-- The job-end refresh of the problem list and the card-identity sweep took the job's cards with LIMIT 1000: the cards
-- above it were neither swept (duplicates kept) nor refreshed (until the night). v2 works in bounded portions with a
-- continuation (p_after = the last card of the previous portion, cards in id order); every portion is safe to repeat
-- (the sweep and the apply are idempotent). pipeline-supervisor calls it until done. v1 is kept unchanged.
SET lock_timeout = '5s'; SET statement_timeout = '120s';

CREATE OR REPLACE FUNCTION public.d10_problem_cards_refresh_job_v2(p_job_id uuid, p_after uuid DEFAULT NULL, p_limit integer DEFAULT 300)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
 SET statement_timeout TO '20s'
AS $function$
DECLARE
  v_limit integer := least(greatest(coalesce(p_limit, 300), 1), 500);
  v_ids uuid[];
  v_page uuid[];
  v_i integer;
  v_n integer := 0;
  v_sweep text := 'ok';
  v_applied boolean := true;
BEGIN
  IF p_job_id IS NULL THEN RAISE EXCEPTION 'INVALID_JOB_ID'; END IF;
  SELECT coalesce(array_agg(q.c ORDER BY q.c), '{}') INTO v_ids FROM (
    SELECT DISTINCT coalesce(i.lexeme_id, e.lexeme_id) AS c
    FROM public.lexeme_processing_items i
    LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
    WHERE i.job_id = p_job_id AND coalesce(i.lexeme_id, e.lexeme_id) IS NOT NULL
      AND (p_after IS NULL OR coalesce(i.lexeme_id, e.lexeme_id) > p_after)
    ORDER BY 1 LIMIT v_limit) q;
  IF cardinality(v_ids) = 0 THEN
    RETURN jsonb_build_object('ok', true, 'cards', 0, 'problems_written', 0, 'next_after', NULL, 'done', true);
  END IF;
  -- C-1123-29 card identity of this portion: hide proven duplicates / unconfirmed POS cards, restore broken ones
  BEGIN
    PERFORM 1 FROM public.d10_card_identity_sweep_v1(v_ids, p_job_id, false);
  EXCEPTION WHEN OTHERS THEN
    v_sweep := 'failed: ' || left(SQLERRM, 200);
    RAISE WARNING 'C-1206-06 card identity sweep failed for job % portion after %: %', p_job_id, p_after, SQLERRM;
  END;
  -- same lock as private.d10_problem_cards_refresh_step_v1: never two writers of the cache at once
  IF pg_try_advisory_xact_lock(hashtextextended('d10_problem_cards_refresh_v1', 1111)) THEN
    FOR v_i IN 0 .. (cardinality(v_ids) - 1) / 50 LOOP
      v_page := v_ids[v_i * 50 + 1 : v_i * 50 + 50];
      v_n := v_n + private.d10_problem_cards_apply_v1(v_page);
    END LOOP;
  ELSE
    v_applied := false;   -- the cron refresh step is running; it catches these cards up
  END IF;
  RETURN jsonb_build_object('ok', true, 'cards', cardinality(v_ids), 'problems_written', v_n,
    'problems_applied', v_applied, 'sweep', v_sweep,
    'next_after', CASE WHEN cardinality(v_ids) = v_limit THEN v_ids[cardinality(v_ids)] END,
    'done', cardinality(v_ids) < v_limit);
END
$function$;
REVOKE ALL ON FUNCTION public.d10_problem_cards_refresh_job_v2(uuid, uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_problem_cards_refresh_job_v2(uuid, uuid, integer) TO service_role;

-- Check (read-only)
SELECT 'd10_problem_cards_refresh_job_v2' AS object,
  to_regprocedure('public.d10_problem_cards_refresh_job_v2(uuid,uuid,integer)') IS NOT NULL AS ok;
