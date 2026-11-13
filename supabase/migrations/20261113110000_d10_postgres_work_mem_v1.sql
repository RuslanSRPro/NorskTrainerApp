-- D10_postgres_work_mem_v1 (13.11.2026 10:20): the Disk IO Budget warning came back with no analysis running.
-- 500 (since 13.11 07:50): the Supabase dashboard query that lists all functions (pg-meta, "with f as ( -- CTE with sane
-- arg_modes ...") wrote 154 MB of temp files in 14 calls - everything else together ~0 MB of temp. 509: it runs as role
-- postgres, 1.5 s and 11 MB of temp per call (823 + 71 functions, default work_mem 2184 kB); it runs whenever the SQL
-- editor / functions page / Supabase assistant reads the schema.
-- Now role postgres gets work_mem 32MB (new sessions). Affects: dashboard (SQL editor, pg-meta), pg_cron jobs, migrations
-- run in the SQL editor. NOT affected: the app and the Edge Functions (PostgREST, role authenticator).
-- Memory is taken only by sorts / hashes that need it, only while they run; few postgres sessions run at a time.
-- Rollback: ALTER ROLE postgres RESET work_mem;
ALTER ROLE postgres SET work_mem = '32MB';

SELECT 'postgres role settings' AS check_name, array_to_string(rolconfig, ', ') AS result
FROM pg_roles WHERE rolname = 'postgres';
