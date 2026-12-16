-- Rollback of 20261217100000 (C-1216-18c). Together with the return of the functions of commit 18c; no analysis may run.
-- A job saved under the new order must be finished before it: the old worker reads its chain index by the old order.
BEGIN;
DO $c$ BEGIN IF EXISTS (SELECT 1 FROM public.pipeline_supervisor_state WHERE stage = 'enrichment' AND updated_at > now() - interval '1 day') THEN
  RAISE EXCEPTION 'C1216_18_JOB_RUNNING'; END IF; END $c$;
UPDATE public.pipeline_enrichment_chains SET chain_index = chain_index + 100 WHERE chain_key IN ('expression_ai_fallback', 'authoritative_ai_fallback', 'translation_reorder', 'translation_canonicalization');
UPDATE public.pipeline_enrichment_chains c SET chain_index = n.i FROM (VALUES ('expression_ai_fallback', 6), ('authoritative_ai_fallback', 7),
  ('translation_reorder', 8), ('translation_canonicalization', 9)) n(k, i) WHERE c.chain_key = n.k;
DO $p$ DECLARE d text; a text := $x$
              or (t.source = 'ai_fallback' and coalesce(t.enrichment_evidence #>> '{review,status}', '') = 'accepted'),$x$; BEGIN
  d := pg_get_functiondef('public.get_completion_evidence_snapshot_v1(uuid,text,integer,text)'::regprocedure);
  d := replace(d, E'\r', ''); a := replace(a, E'\r', '');   -- pasted with Windows line ends
  IF (length(d) - length(replace(d, a, ''))) <> length(a) THEN RAISE EXCEPTION 'C1216_18_ANCHOR'; END IF;
  EXECUTE replace(d, a, ','); END $p$;
COMMIT;
