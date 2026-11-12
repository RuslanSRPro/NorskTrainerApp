-- D10_supervisor_kick_v1 (12.11.2026, tempo): the next supervisor tick starts right away when a tick used up its
-- time budget and work is left, instead of waiting for the next minute of cron.
-- Found (495, ta 83c2fb85): 4.2 min of 20.6 were pauses between ticks - a tick works ~40 s, then waits for cron.
-- pipeline-supervisor calls this function at the end of such a tick. The request goes out from the database (pg_net),
-- like the cron call - it is NOT an Edge Function -> Edge Function call (no use of the Supabase per-chain budget, P1).
-- kick_depth counts the immediate ticks in a row; the supervisor stops kicking at its limit, cron keeps running as
-- before and starts a new row with depth 0. Same URL, key and timeout as call_pipeline_supervisor().
-- Only service_role may call it.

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

SELECT 'd10_kick_pipeline_supervisor_v1 exists' AS check_name,
  (to_regprocedure('public.d10_kick_pipeline_supervisor_v1(integer)') IS NOT NULL)::text AS result
UNION ALL
SELECT 'anon cannot execute',
  (NOT has_function_privilege('anon', 'public.d10_kick_pipeline_supervisor_v1(integer)', 'EXECUTE'))::text
UNION ALL
SELECT 'service_role can execute',
  has_function_privilege('service_role', 'public.d10_kick_pipeline_supervisor_v1(integer)', 'EXECUTE')::text;
