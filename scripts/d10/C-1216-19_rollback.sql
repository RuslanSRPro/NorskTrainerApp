-- Rollback of 20261217120000 (C-1216-19): the rule of the same Lexin sense is taken out.
BEGIN;
DO $p$ DECLARE d text; i integer; j integer; e text := replace($x$e.enrichment_evidence)
          THEN 'own'
$x$, E'\r', ''); BEGIN
  d := replace(pg_get_functiondef('private.d10_card_example_candidates_v1(uuid[])'::regprocedure), E'\r', '');
  i := position('        -- C-1216-18 (D114)' IN d); j := position(e IN d);
  IF i = 0 OR j < i THEN RAISE EXCEPTION 'C1216_19_ANCHOR'; END IF;
  EXECUTE left(d, i - 1) || substr(d, j + length(e)); END $p$;
DROP FUNCTION private.d10_example_same_lexin_sense_v1(uuid, uuid, text, text, text, jsonb);
DROP FUNCTION private.d10_uk_stem_v1(text);
COMMIT;
