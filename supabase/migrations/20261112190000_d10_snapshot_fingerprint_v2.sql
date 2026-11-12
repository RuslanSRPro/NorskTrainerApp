-- D10_snapshot_fingerprint_v2 (12.11.2026 22:55): Disk IO Budget warning. The biggest disk user (500, since 20:46):
-- get_completion_evidence_snapshot_v1 (via v2) - 401 MB written, 399 MB of it TEMP files, 159 calls. Cause: the snapshot
-- fingerprint sorted the FULL text (to_jsonb) of every row of the job (items, lexemes, expressions, forms, translations,
-- evidence, relations) and hashed it; the sort spills to disk, and it runs on every page of a completion check and on every
-- status request of a finished job (get-job-status).
-- Now: each row is hashed first and the 32-character hashes are sorted and hashed. Same change detection (any changed row
-- changes the token), no big sort. Token prefix md5 -> md5v2 (tokens are compared only within one check, page 1 against the
-- next pages; a check running at the moment of the change gets "snapshot changed" once and repeats).
-- Patched on the LIVE text (rule Q4, anchor compared without CR - rule Q4a); exactly one match or nothing changes;
-- a repeated run does nothing. Rollback: analysis-matrix/db-live/functions/public.get_completion_evidence_snapshot_v1.sql.

DO $mig$
DECLARE
  v_def text := replace(pg_get_functiondef(
    'public.get_completion_evidence_snapshot_v1(uuid,text,integer,text)'::regprocedure), E'\r', '');
  v_a constant text := replace($a$    'md5:' || md5(coalesce(string_agg(fr.value, E'\n' order by fr.value), 'empty')),$a$, E'\r', '');
  v_n constant text := replace($n$    -- D10_snapshot_fingerprint_v2 (12.11.2026): hash rows first, sort the short hashes (no temp-file sort)
    'md5v2:' || md5(coalesce(string_agg(md5(fr.value), E'\n' order by md5(fr.value)), 'empty')),$n$, E'\r', '');
  v_count integer;
BEGIN
  IF position('D10_snapshot_fingerprint_v2' IN v_def) > 0 THEN
    RAISE NOTICE 'get_completion_evidence_snapshot_v1: already patched';
    RETURN;
  END IF;
  v_count := (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a);
  IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: anchor found % times in get_completion_evidence_snapshot_v1, nothing changed', v_count; END IF;
  EXECUTE replace(v_def, v_a, v_n);
  RAISE NOTICE 'get_completion_evidence_snapshot_v1: patched';
END
$mig$;

SELECT 'get_completion_evidence_snapshot_v1 patched' AS check_name,
  (position('D10_snapshot_fingerprint_v2' IN pg_get_functiondef(
    'public.get_completion_evidence_snapshot_v1(uuid,text,integer,text)'::regprocedure)) > 0)::text AS result;
