-- Rollback of 20261218120000 (C-1218-04).
BEGIN;
DO $p$ DECLARE r record; d text; a text := $x$private.d10_lexin_pair_accepted_v1(c.source, c.enrichment_evidence, c.example_text, c.translation_uk, c.basis_value, c.basis_sense_ref)$x$; BEGIN
  FOR r IN SELECT * FROM (VALUES ('private.d10_canonical_examples_v2(uuid[])', '4de02d7ceffb68cd7adf5656b0ff4666'),
    ('public.get_lexeme360_examples_v1(uuid[],uuid[])', 'c3f840f0aa5b6590d799dd07c1069066')) v(f, base) LOOP
    d := replace(pg_get_functiondef(r.f::regprocedure), E'\r', '');
    IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION 'C1218_04_ANCHOR %', r.f; END IF;
    EXECUTE replace(d, a, $x$c.source = 'lexin' AND c.enrichment_evidence->'card_sense_check'->>'status' = 'accepted' AND c.enrichment_evidence->'card_sense_check' ? 'rules' AND c.enrichment_evidence->'card_sense_check'->>'card_translation' = c.basis_value$x$);
    IF (SELECT md5(replace(p.prosrc, E'\r', '')) FROM pg_proc p WHERE p.oid = r.f::regprocedure) IS DISTINCT FROM r.base THEN RAISE EXCEPTION 'C1218_04_ROLLBACK %', r.f; END IF;
  END LOOP; END $p$;
DROP FUNCTION private.d10_lexin_pair_accepted_v1(text, jsonb, text, text, text, text);
DROP FUNCTION private.d10_content_rules_version_v1();
COMMIT;
