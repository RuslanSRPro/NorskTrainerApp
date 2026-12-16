-- Rollback of 20261217110000 (C-1216-18d): the rule of the same Lexin sense is taken out.
BEGIN;
DO $p$ DECLARE d text; i integer; j integer; BEGIN
  d := pg_get_functiondef('private.d10_card_example_candidates_v1(uuid[])'::regprocedure);
  i := position('        -- C-1216-18 (D114)' IN d); j := position($x$e.enrichment_evidence)
          THEN 'own'
$x$ IN d);
  IF i = 0 OR j < i THEN RAISE EXCEPTION 'C1216_18_ANCHOR'; END IF;
  EXECUTE left(d, i - 1) || substr(d, j + length($x$e.enrichment_evidence)
          THEN 'own'
$x$)); END $p$;
DROP FUNCTION private.d10_example_same_lexin_sense_v1(uuid, uuid, text, text, text, jsonb);
DROP FUNCTION private.d10_uk_stem_v1(text);
COMMIT;
