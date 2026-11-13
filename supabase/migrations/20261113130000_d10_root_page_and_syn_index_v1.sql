-- D10_root_page_and_syn_index_v1 (13.11.2026, plan items 3 + 4).
-- 3) refresh_verified_job_expression_root_page_v1(job, offset) is called once per root (offset 0, 1, 2 ...) and built the
--    sorted DISTINCT list of the job's roots TWICE per call (once for OFFSET, once for "has more"). Now the list is built
--    once into an array; the root at the offset and has_more come from it. Same input, same answer.
-- 4) synonym_candidate_queue.source_job_id had no index (Supabase advisor: unindexed foreign key); get-job-status reads
--    the child synonym jobs by it on every opening of a job window. The column is set when a candidate is created and
--    not changed later -> the index does not stop HOT updates. Small table (3.3 MB): plain CREATE INDEX, short lock.
-- Patched on the LIVE text (rule Q4, anchors compared without CR - rule Q4a); exactly one match or nothing changes;
-- a repeated run does nothing. Rollback: analysis-matrix/db-live/functions/public.refresh_verified_job_expression_root_page_v1.sql;
-- DROP INDEX public.synonym_candidate_source_job_idx_v1.

DO $mig$
DECLARE
  v_def text := replace(pg_get_functiondef('public.refresh_verified_job_expression_root_page_v1(uuid,integer)'::regprocedure), E'\r', '');
  v_a1 constant text := replace($a$  SELECT roots.root_lexeme_id INTO v_root_id
  FROM (
    SELECT DISTINCT b.root_lexeme_id
    FROM public.lexeme_processing_items i
    JOIN private.lexeme360_expression_roots_v1 b
      ON b.expression_id = i.expression_id
    WHERE i.job_id = p_job_id
      AND i.result_summary->>'promotion_status' = 'expression_promoted'
  ) roots ORDER BY roots.root_lexeme_id OFFSET p_offset LIMIT 1;$a$, E'\r', '');
  v_n1 constant text := replace($n$  -- D10_root_page_and_syn_index_v1: the sorted root list once per call (was: built twice)
  SELECT coalesce(array_agg(roots.root_lexeme_id ORDER BY roots.root_lexeme_id), '{}'::uuid[]) INTO v_roots
  FROM (
    SELECT DISTINCT b.root_lexeme_id
    FROM public.lexeme_processing_items i
    JOIN private.lexeme360_expression_roots_v1 b
      ON b.expression_id = i.expression_id
    WHERE i.job_id = p_job_id
      AND i.result_summary->>'promotion_status' = 'expression_promoted'
  ) roots;
  v_root_id := v_roots[p_offset + 1];$n$, E'\r', '');
  v_a2 constant text := replace($a$  SELECT EXISTS (
    SELECT 1 FROM (
      SELECT DISTINCT b.root_lexeme_id
      FROM public.lexeme_processing_items i
      JOIN private.lexeme360_expression_roots_v1 b
        ON b.expression_id = i.expression_id
      WHERE i.job_id = p_job_id
        AND i.result_summary->>'promotion_status' = 'expression_promoted'
    ) roots ORDER BY roots.root_lexeme_id OFFSET (p_offset + 1) LIMIT 1
  ) INTO v_has_more;$a$, E'\r', '');
  v_n2 constant text := replace($n$  v_has_more := cardinality(v_roots) > p_offset + 1;$n$, E'\r', '');
  v_a3 constant text := replace($a$  v_has_more boolean;$a$, E'\r', '');
  v_n3 constant text := replace($n$  v_has_more boolean;
  v_roots uuid[];$n$, E'\r', '');
  v_c1 integer; v_c2 integer; v_c3 integer;
BEGIN
  IF position('D10_root_page_and_syn_index_v1' IN v_def) > 0 THEN
    RAISE NOTICE 'refresh_verified_job_expression_root_page_v1: already patched';
  ELSE
    v_c1 := (length(v_def) - length(replace(v_def, v_a1, ''))) / length(v_a1);
    v_c2 := (length(v_def) - length(replace(v_def, v_a2, ''))) / length(v_a2);
    v_c3 := (length(v_def) - length(replace(v_def, v_a3, ''))) / length(v_a3);
    IF v_c1 <> 1 OR v_c2 <> 1 OR v_c3 <> 1 THEN
      RAISE EXCEPTION 'STOP: anchors found %/%/% times in refresh_verified_job_expression_root_page_v1, nothing changed', v_c1, v_c2, v_c3;
    END IF;
    EXECUTE replace(replace(replace(v_def, v_a1, v_n1), v_a2, v_n2), v_a3, v_n3);
    RAISE NOTICE 'refresh_verified_job_expression_root_page_v1: patched';
  END IF;
END
$mig$;

CREATE INDEX IF NOT EXISTS synonym_candidate_source_job_idx_v1
  ON public.synonym_candidate_queue USING btree (source_job_id) WHERE source_job_id IS NOT NULL;

SELECT 'root page patched' AS check_name,
  (position('D10_root_page_and_syn_index_v1' IN pg_get_functiondef('public.refresh_verified_job_expression_root_page_v1(uuid,integer)'::regprocedure)) > 0)::text AS result
UNION ALL
SELECT 'source_job_id index exists', (to_regclass('public.synonym_candidate_source_job_idx_v1') IS NOT NULL)::text;
