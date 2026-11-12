-- 465: read only. Live definitions for analysis-matrix/db-live (one CSV, split by Export-DbLive_v1.ps1).
-- Before running: set the result row limit in the SQL editor to "No limit", then Export -> Download CSV.
-- Contents: all functions/procedures in schemas public + private (extension-owned excluded),
-- cron jobs, indexes and user triggers in public + private, plus one 'meta' row with counts per kind
-- (the script checks the CSV against it, so a truncated export is detected).
SET statement_timeout = '120s';
WITH f AS (
  SELECT n.nspname::text AS s, p.proname::text AS nm,
         pg_get_function_identity_arguments(p.oid) AS a, pg_get_functiondef(p.oid) AS b
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname IN ('public', 'private')
    AND p.prokind IN ('f', 'p')
    AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
), r AS (
  SELECT 'function'::text AS kind, s, nm, a, b FROM f
  UNION ALL
  SELECT 'cron', 'cron', coalesce(jobname, 'job_' || jobid), schedule || ' | active=' || active::text, command
  FROM cron.job
  UNION ALL
  SELECT 'index', schemaname::text, tablename::text, indexname::text, indexdef
  FROM pg_indexes WHERE schemaname IN ('public', 'private')
  UNION ALL
  SELECT 'trigger', n.nspname::text, c.relname::text, t.tgname::text, pg_get_triggerdef(t.oid)
  FROM pg_trigger t
  JOIN pg_class c ON c.oid = t.tgrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE NOT t.tgisinternal AND n.nspname IN ('public', 'private')
)
SELECT kind, schema_name, obj_name, args, body FROM (
  SELECT kind, s AS schema_name, nm AS obj_name, a AS args, b AS body FROM r
  UNION ALL
  SELECT 'meta', '', 'counts',
         (SELECT jsonb_object_agg(kind, cnt)::text FROM (SELECT kind, count(*) AS cnt FROM r GROUP BY kind) x), ''
) z
ORDER BY kind, schema_name, obj_name, args;
