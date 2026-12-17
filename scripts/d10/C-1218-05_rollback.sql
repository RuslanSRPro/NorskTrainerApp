-- Rollback of 20261218130000 (C-1218-05).
BEGIN;
DO $p$ DECLARE d text; a text := $x$WHEN c.sense_class = 'checked' AND c.translated THEN CASE WHEN private.d10_lexin_pair_accepted_v1(c.source, c.enrichment_evidence, c.example_text, c.translation_uk, basis.value, basis.sense_ref) THEN 0 ELSE 1 END$x$; f regprocedure := 'private.d10_card_example_candidates_v1(uuid[])'; BEGIN
  d := replace(pg_get_functiondef(f), E'\r', '');
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION 'C1218_05_ANCHOR'; END IF;
  EXECUTE replace(d, a, $x$WHEN c.sense_class = 'checked' AND c.translated THEN 1$x$);
  IF (SELECT md5(replace(p.prosrc, E'\r', '')) FROM pg_proc p WHERE p.oid = f) IS DISTINCT FROM '85cc09f0ecb2911b25698915f03a0e63' THEN RAISE EXCEPTION 'C1218_05_ROLLBACK'; END IF;
END $p$;
COMMIT;
