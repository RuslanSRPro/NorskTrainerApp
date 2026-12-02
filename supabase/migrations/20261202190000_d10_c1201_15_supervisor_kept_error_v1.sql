-- 20261202190000_d10_c1201_15_supervisor_kept_error_v1.sql  (C-1201-15, decided 02.12.2026)
-- The supervisor cleared last_error on the next successful step and on the finish, so the reason of a skipped
-- orchestrator stage (job 5bd9b367: HTTP 500 of the promotion) was gone. Now pipeline-supervisor also writes the last
-- real error into last_error_kept (+ last_error_kept_at); a state without an error leaves it as it is.
-- Additive: two nullable columns, nothing else changes. Run BEFORE deploying pipeline-supervisor (without the columns
-- the function saves its state as before). Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

ALTER TABLE public.pipeline_supervisor_state
  ADD COLUMN IF NOT EXISTS last_error_kept text,
  ADD COLUMN IF NOT EXISTS last_error_kept_at timestamptz;

COMMENT ON COLUMN public.pipeline_supervisor_state.last_error_kept IS
  'C-1201-15: the last real error of the job (last_error is cleared by later steps); diagnostics only';

-- Check (read-only, light)
SELECT 'columns' AS part, string_agg(column_name || ' ' || data_type, ', ' ORDER BY column_name) AS detail
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'pipeline_supervisor_state' AND column_name LIKE 'last_error%';
