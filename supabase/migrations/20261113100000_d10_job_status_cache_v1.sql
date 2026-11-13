-- D10_job_status_cache_v1 (13.11.2026, agreed): the window of a finished job opens from a saved completion check.
-- Found: every opening of a finished job in the app (get-job-status) re-ran the full completion check (snapshot pages,
-- each >= 1 s via PostgREST, 506: up to 7.8 s) - the user waits tens of seconds every time.
-- Now get-job-status saves the evaluated check here with a cheap stamp of the job (job / supervisor row, items: last
-- change and count) and on the next opening returns it at once while the stamp is the same. A saved check older than
-- 15 min is refreshed in the background (other jobs may change the same cards). Problem list, child jobs, learner items
-- stay read fresh on every opening.
-- RLS on, no policies: only service_role (the Edge Functions) reads and writes.

CREATE TABLE IF NOT EXISTS public.d10_job_status_cache_v1 (
  job_id uuid PRIMARY KEY REFERENCES public.lexeme_processing_jobs(id) ON DELETE CASCADE,
  stamp text NOT NULL,
  payload jsonb NOT NULL,
  computed_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.d10_job_status_cache_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.d10_job_status_cache_v1 FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.d10_job_status_cache_v1 TO service_role;
COMMENT ON TABLE public.d10_job_status_cache_v1 IS
  'D10 13.11.2026: saved completion check of a finished job for get-job-status; valid while d10_job_status_stamp_v1 is unchanged.';

-- Cheap stamp of everything the job itself changes: job row, supervisor row, items (last change + count).
CREATE OR REPLACE FUNCTION public.d10_job_status_stamp_v1(p_job_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $fn$
  SELECT concat_ws('|',
    (SELECT j.status || '@' || j.updated_at::text FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id),
    (SELECT coalesce(s.stage, '-') || '@' || s.updated_at::text FROM public.pipeline_supervisor_state s WHERE s.job_id = p_job_id),
    (SELECT count(*)::text || '@' || coalesce(max(i.updated_at)::text, '-') FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id));
$fn$;
REVOKE ALL ON FUNCTION public.d10_job_status_stamp_v1(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.d10_job_status_stamp_v1(uuid) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_job_status_stamp_v1(uuid) TO service_role;

SELECT 'cache table exists' AS check_name, (to_regclass('public.d10_job_status_cache_v1') IS NOT NULL)::text AS result
UNION ALL
SELECT 'rls enabled', (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.d10_job_status_cache_v1'::regclass)::text
UNION ALL
SELECT 'stamp of gå 391a22d6', coalesce(public.d10_job_status_stamp_v1('391a22d6-117f-472d-9edc-35ba47cf65bb'), 'null');
