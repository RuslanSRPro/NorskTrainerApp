-- Isolated inputs, no writes. Expect zero mismatches.
WITH jobs(job_id,expected) AS (VALUES (1,2),(2,1),(3,1),(4,1),(5,1),(6,0)),
fixtures(id,status,summary) AS (VALUES
 (1,'completed','{"execution_completed":true,"supervisor_completed_at":"2026-12-13T00:02:00Z"}'::jsonb),
 (2,'completed','{}'),
 (3,'completed','{"execution_completed":true,"supervisor_completed_at":"2026-13-30T00:03:00Z"}'),
 (4,'completed','{"execution_completed":true,"supervisor_completed_at":"2026-12-13T00:00:00Z"}'),
 (5,'completed','{"execution_completed":false,"supervisor_completed_at":"2026-12-13T00:02:00Z"}'),
 (6,'processing','{}')),
inputs AS (SELECT *, '2026-12-13T00:01:00Z'::timestamptz finished_at FROM fixtures),
checks AS (SELECT job_id, CASE WHEN expected>0 THEN '2026-12-13T00:00:00Z'::timestamptz+expected*interval '1 minute' END wanted,
(SELECT max(greatest(j.finished_at,
       CASE WHEN j.summary->'execution_completed' = 'true'::jsonb
              AND fin.stamp ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T'
              AND pg_input_is_valid(fin.stamp, 'timestamptz')
            THEN fin.stamp::timestamptz END))
     FROM inputs j
     CROSS JOIN LATERAL (SELECT j.summary->>'supervisor_completed_at' AS stamp) fin
     WHERE j.id=h.job_id AND j.status = 'completed') actual FROM jobs h)
SELECT count(*) AS cases, count(*) FILTER (WHERE actual IS DISTINCT FROM wanted) AS mismatches FROM checks;
