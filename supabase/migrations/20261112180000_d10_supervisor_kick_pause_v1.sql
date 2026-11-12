-- D10_supervisor_kick_pause_v1 (12.11.2026 22:45): EMERGENCY pause of "next tick right away" (C-1112-26).
-- The database warned about compute exhaustion during gå (391a22d6) after the immediate ticks were switched on.
-- The kick function stays, but does nothing: the supervisor keeps calling it, no extra tick is started; cron (every
-- minute) runs as before. Reversible: re-run 20261112160000_d10_supervisor_kick_v1.sql to switch it back on.
CREATE OR REPLACE FUNCTION public.d10_kick_pipeline_supervisor_v1(p_depth integer)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $fn$
BEGIN
  -- D10_supervisor_kick_pause_v1: paused, cron only.
  RETURN;
END;
$fn$;

REVOKE ALL ON FUNCTION public.d10_kick_pipeline_supervisor_v1(integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_kick_pipeline_supervisor_v1(integer) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_kick_pipeline_supervisor_v1(integer) TO service_role;

SELECT 'kick paused' AS check_name,
  (position('D10_supervisor_kick_pause_v1' IN pg_get_functiondef('public.d10_kick_pipeline_supervisor_v1(integer)'::regprocedure)) > 0)::text AS result;
