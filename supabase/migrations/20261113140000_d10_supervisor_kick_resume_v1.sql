-- D10_supervisor_kick_resume_v1 (13.11.2026, plan item 6): "next tick right away" (C-1112-26) is switched back on.
-- It was paused on 12.11 22:46 (20261112180000) at the Disk IO Budget warning. The main disk user was found and removed
-- since: temp files of the completion snapshot (399 MB / 2 h -> 0, C-1112-31) and of the dashboard query (work_mem of role
-- postgres, C-1113-03). The kick itself adds no work, it only removes the ~20 s pauses between ticks (ta: 4.2 min).
-- Guards in pipeline-supervisor (unchanged): only when the tick used its time budget and the job still has work; waits
-- (residue, rate limit) keep the one-minute cron rhythm; at most 20 immediate ticks in a row.
-- Same function body as 20261112160000. Pause again: re-run 20261112180000_d10_supervisor_kick_pause_v1.sql.

CREATE OR REPLACE FUNCTION public.d10_kick_pipeline_supervisor_v1(p_depth integer)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $fn$
DECLARE
  k text;
BEGIN
  IF p_depth IS NULL OR p_depth < 1 OR p_depth > 100 THEN
    RAISE EXCEPTION 'INVALID_SUPERVISOR_KICK_DEPTH';
  END IF;

  SELECT decrypted_secret INTO k
  FROM vault.decrypted_secrets
  WHERE name = 'service_role_key';

  PERFORM net.http_post(
    url := 'https://kevpkawrbtovrgyjkkvu.supabase.co/functions/v1/pipeline-supervisor',
    headers := jsonb_build_object(
      'apikey', k,
      'Authorization', 'Bearer ' || k,
      'Content-Type', 'application/json'
    ),
    body := jsonb_build_object('kick_depth', p_depth),
    timeout_milliseconds := 120000
  );
END;
$fn$;

REVOKE ALL ON FUNCTION public.d10_kick_pipeline_supervisor_v1(integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_kick_pipeline_supervisor_v1(integer) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_kick_pipeline_supervisor_v1(integer) TO service_role;

SELECT 'kick active (not the pause body)' AS check_name,
  (position('D10_supervisor_kick_pause_v1' IN pg_get_functiondef('public.d10_kick_pipeline_supervisor_v1(integer)'::regprocedure)) = 0)::text AS result
UNION ALL
SELECT 'd10_kick_pipeline_supervisor_v1 exists',
  (to_regprocedure('public.d10_kick_pipeline_supervisor_v1(integer)') IS NOT NULL)::text AS result
UNION ALL
SELECT 'anon cannot execute',
  (NOT has_function_privilege('anon', 'public.d10_kick_pipeline_supervisor_v1(integer)', 'EXECUTE'))::text
UNION ALL
SELECT 'service_role can execute',
  has_function_privilege('service_role', 'public.d10_kick_pipeline_supervisor_v1(integer)', 'EXECUTE')::text;
