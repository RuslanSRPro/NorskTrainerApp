-- C-1216-18 / M332 (D113): (1) the Lexin order and canonical text before the AI chains: the progress table follows the worker;
-- (2) an approved AI text of a word is canonical by its review (no second choice cuts it any more).
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $check$
DECLARE v text;
BEGIN
  SELECT md5(replace(p.prosrc, E'\r', '')) INTO v FROM pg_proc p WHERE p.oid = 'public.get_completion_evidence_snapshot_v1(uuid,text,integer,text)'::regprocedure;
  IF v IS DISTINCT FROM 'ca801b2353b407b5a3d98ca57fb8a0fd' THEN RAISE EXCEPTION 'C1216_18_BASELINE_DIFFERS snapshot: %', v; END IF;
  -- the indexes of the chains move: no job may stand between them (an older unfinished state is moved by the worker itself)
  IF EXISTS (SELECT 1 FROM public.pipeline_supervisor_state WHERE stage = 'enrichment' AND updated_at > now() - interval '1 hour') THEN
    RAISE EXCEPTION 'C1216_18_JOB_RUNNING: wait until the running analysis is finished'; END IF;
END $check$;

-- (1)
UPDATE public.pipeline_enrichment_chains SET chain_index = chain_index + 100 WHERE chain_key IN ('expression_ai_fallback', 'authoritative_ai_fallback', 'translation_reorder', 'translation_canonicalization');
UPDATE public.pipeline_enrichment_chains c SET chain_index = n.i FROM (VALUES ('translation_reorder', 6), ('translation_canonicalization', 7),
  ('expression_ai_fallback', 8), ('authoritative_ai_fallback', 9)) n(k, i) WHERE c.chain_key = n.k;

DO $patch$
DECLARE d text; a text; b text;
BEGIN
  -- (2) an AI row of a word is published with one approved text: it is the canonical one without a second choice
  d := pg_get_functiondef('public.get_completion_evidence_snapshot_v1(uuid,text,integer,text)'::regprocedure);
  a := $x$'canonical', nullif(t.canonical_translation, '') is not null,$x$;
  b := $x$'canonical', nullif(t.canonical_translation, '') is not null
              or (t.source = 'ai_fallback' and coalesce(t.enrichment_evidence #>> '{review,status}', '') = 'accepted'),$x$;
  IF (length(d) - length(replace(d, a, ''))) <> length(a) THEN RAISE EXCEPTION 'C1216_18_ANCHOR snapshot'; END IF;
  EXECUTE replace(d, a, b);
END $patch$;
COMMIT;
