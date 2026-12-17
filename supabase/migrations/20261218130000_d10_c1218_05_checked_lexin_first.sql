-- C-1218-05 (D123): a Lexin sentence accepted for what the card shows now stands in the first group, before an AI example.
-- Was: without an address it stayed behind the AI example made for the card, although it had been paid for and accepted
-- (foreta, fullføre, gape, grøsse, mette, dypfryse in job 7c20e37a). No row is changed.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $patch$
DECLARE d text; a text := $x$WHEN c.sense_class = 'checked' AND c.translated THEN 1$x$; b text := $x$WHEN c.sense_class = 'checked' AND c.translated THEN CASE WHEN private.d10_lexin_pair_accepted_v1(c.source, c.enrichment_evidence, c.example_text, c.translation_uk, basis.value, basis.sense_ref) THEN 0 ELSE 1 END$x$; f regprocedure := 'private.d10_card_example_candidates_v1(uuid[])';
BEGIN
  IF (SELECT md5(replace(p.prosrc, E'\r', '')) FROM pg_proc p WHERE p.oid = f) IS DISTINCT FROM '85cc09f0ecb2911b25698915f03a0e63' THEN RAISE EXCEPTION 'C1218_05_BASELINE_DIFFERS'; END IF;
  d := replace(pg_get_functiondef(f), E'\r', '');
  IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION 'C1218_05_ANCHOR'; END IF;
  EXECUTE replace(d, a, b);
END $patch$;
COMMIT;
