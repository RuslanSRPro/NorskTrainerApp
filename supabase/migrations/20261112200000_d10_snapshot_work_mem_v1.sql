-- D10_snapshot_work_mem_v1 (12.11.2026 23:00): the completion snapshot no longer spills to temp files.
-- 501: one call for gå (391a22d6) = 2.65 MB of temp files with the default work_mem (2184 kB on this compute);
-- 502: the same call with work_mem 16MB = 0.00 MB. Before (500, 2 h): 399 MB of temp files in 159 calls - the biggest
-- disk user behind the Disk IO Budget warning. The setting applies only while these functions run (v2 calls v1, the
-- setting is inherited; v1 also has it for its direct callers); the rest of the database keeps its work_mem.
-- Memory: up to 16 MB per sort / hash step of one call, only during the call (a few calls at a time: auditor, status).
-- Repeated run: same result. Rollback: ALTER FUNCTION ... RESET work_mem;
ALTER FUNCTION public.get_completion_evidence_snapshot_v1(uuid, text, integer, text) SET work_mem = '16MB';
ALTER FUNCTION public.get_completion_evidence_snapshot_v2(uuid, text, integer, text) SET work_mem = '16MB';

SELECT p.proname AS check_name, coalesce(array_to_string(p.proconfig, ', '), '-') AS result
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('get_completion_evidence_snapshot_v1', 'get_completion_evidence_snapshot_v2')
ORDER BY 1;
