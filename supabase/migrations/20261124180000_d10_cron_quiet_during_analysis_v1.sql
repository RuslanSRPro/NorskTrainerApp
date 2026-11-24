-- C-1123-19 (agreed 24.11): background cron jobs do not compete with a running text analysis.
-- Found (686/687, Disk IO budget warning): d10-problem-cards-refresh every 5 min (mean 3.4 s, 7.1 s after C-1123-15,
-- 3234 runs ~ 3 h total) and d10-synonym-bm-tick every 5 min (whole-base walk is off; it runs the after-analysis
-- synonym maintenance: retries, dispatch, refresh queue - 1.9 s, many writes) run during analyses.
-- Now:
--  1) private.d10_analysis_active_v1(): true while an analysis job is running (supervisor stage not terminal and
--     updated in the last 30 min, or a job younger than 10 min without a supervisor row yet).
--  2) d10-problem-cards-refresh: at night only (*/5 01-03 UTC = 02:00-04:55 Oslo in winter, 03:00-05:55 in
--     summer; 36 steps of 300 cards - a full cycle of ~4 900 cards needs ~17) and skipped while an analysis runs.
--     The cards of each analysis are refreshed at its end by the supervisor (d10_problem_cards_refresh_job_v1,
--     unchanged).
--  3) d10-synonym-bm-tick: same schedule as now, skipped while an analysis runs (the synonyms of a job are then
--     handled right after it).
-- Functions are not changed - only the cron schedule / command. The old schedule and command are saved in
-- private.d10_cron_command_backup_v1 (rollback: query at the end of the file, commented). Stops without changes if a
-- cron command does not have the expected call.

CREATE TABLE IF NOT EXISTS private.d10_cron_command_backup_v1 (
  jobname text NOT NULL, schedule text NOT NULL, command text NOT NULL, change text NOT NULL,
  saved_at timestamptz NOT NULL DEFAULT now());
REVOKE ALL ON private.d10_cron_command_backup_v1 FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.d10_analysis_active_v1()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private'
AS $f$
  SELECT EXISTS (
      SELECT 1 FROM public.pipeline_supervisor_state s
      WHERE coalesce(s.stage, '') NOT IN ('done', 'needs_manual_review')
        AND s.updated_at > now() - interval '30 minutes')
    OR EXISTS (
      SELECT 1 FROM public.lexeme_processing_jobs j
      WHERE j.created_at > now() - interval '10 minutes'
        AND NOT EXISTS (SELECT 1 FROM public.pipeline_supervisor_state s WHERE s.job_id = j.id))
$f$;
REVOKE ALL ON FUNCTION private.d10_analysis_active_v1() FROM PUBLIC, anon, authenticated;

DO $mig$
DECLARE
  v_job record;
  v_args text;
  v_new text;
BEGIN
  -- 1. problem cards refresh
  SELECT jobid, schedule, command INTO v_job FROM cron.job WHERE jobname = 'd10-problem-cards-refresh';
  IF NOT FOUND THEN RAISE EXCEPTION 'C-1123-19: cron job d10-problem-cards-refresh not found - nothing changed'; END IF;
  IF position('d10_analysis_active_v1' IN v_job.command) = 0 THEN
    v_args := substring(v_job.command FROM 'private\.d10_problem_cards_refresh_step_v1\(([^)]*)\)');
    IF v_args IS NULL THEN
      RAISE EXCEPTION 'C-1123-19: unexpected command of d10-problem-cards-refresh: % - nothing changed', v_job.command;
    END IF;
    INSERT INTO private.d10_cron_command_backup_v1 (jobname, schedule, command, change)
    VALUES ('d10-problem-cards-refresh', v_job.schedule, v_job.command, 'C-1123-19 night + quiet during analysis');
    v_new := 'SET statement_timeout = ''25s''; SELECT CASE WHEN private.d10_analysis_active_v1() THEN NULL '
          || 'ELSE private.d10_problem_cards_refresh_step_v1(' || v_args || ') END;';
    PERFORM cron.alter_job(v_job.jobid, schedule := '*/5 1-3 * * *', command := v_new);
  END IF;

  -- 2. synonym BM tick (after-analysis maintenance)
  SELECT jobid, schedule, command INTO v_job FROM cron.job WHERE jobname = 'd10-synonym-bm-tick';
  IF NOT FOUND THEN RAISE EXCEPTION 'C-1123-19: cron job d10-synonym-bm-tick not found - nothing changed'; END IF;
  IF position('d10_analysis_active_v1' IN v_job.command) = 0 THEN
    IF position('public.d10_synonym_bm_tick_v1()' IN v_job.command) = 0 THEN
      RAISE EXCEPTION 'C-1123-19: unexpected command of d10-synonym-bm-tick: % - nothing changed', v_job.command;
    END IF;
    INSERT INTO private.d10_cron_command_backup_v1 (jobname, schedule, command, change)
    VALUES ('d10-synonym-bm-tick', v_job.schedule, v_job.command, 'C-1123-19 quiet during analysis');
    v_new := replace(v_job.command, 'public.d10_synonym_bm_tick_v1()',
      'CASE WHEN private.d10_analysis_active_v1() THEN NULL ELSE public.d10_synonym_bm_tick_v1() END');
    PERFORM cron.alter_job(v_job.jobid, command := v_new);
  END IF;
END
$mig$;

-- check (what cron runs now):
SELECT jobname, schedule, command, active FROM cron.job
WHERE jobname IN ('d10-problem-cards-refresh', 'd10-synonym-bm-tick') ORDER BY jobname;

-- ROLLBACK (only if needed; restores the saved schedule and command):
-- SELECT cron.alter_job(j.jobid, schedule := b.schedule, command := b.command)
-- FROM cron.job j JOIN LATERAL (SELECT * FROM private.d10_cron_command_backup_v1 b
--   WHERE b.jobname = j.jobname ORDER BY b.saved_at LIMIT 1) b ON true
-- WHERE j.jobname IN ('d10-problem-cards-refresh', 'd10-synonym-bm-tick');
