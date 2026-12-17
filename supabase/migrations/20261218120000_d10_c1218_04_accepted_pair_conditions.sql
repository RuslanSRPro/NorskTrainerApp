-- C-1218-04 (D123): the place an accepted Lexin pair has on the card follows the same conditions as its repeated use in the code
-- (pairAccepted, _shared/lexin-example-order.ts): status, rules in force, card translation, sense, Norwegian and Ukrainian sentence.
-- Was: status, presence of any rules, card translation. No row is changed.
BEGIN;
SET LOCAL lock_timeout = '5s';
-- The content rules in force = CONTENT_RULES_VERSION of translation-review-policy.ts; a test compares the two.
CREATE FUNCTION private.d10_content_rules_version_v1() RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO '' AS $fn$ SELECT 'C-1218-03'::text $fn$;
CREATE FUNCTION private.d10_lexin_pair_accepted_v1(p_source text, p_evidence jsonb, p_nb text, p_uk text, p_value text, p_sense_ref text)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO '' AS $fn$
  SELECT coalesce(p_source = 'lexin' AND k->>'status' = 'accepted' AND k->>'rules' = private.d10_content_rules_version_v1()
    AND btrim(k->>'card_translation') = btrim(p_value) AND btrim(coalesce(k->>'card_sense_ref', '')) = btrim(coalesce(p_sense_ref, ''))
    AND btrim(k->>'example_nb') = btrim(p_nb) AND btrim(k->>'translation_uk') = btrim(p_uk), false)
  FROM (SELECT p_evidence->'card_sense_check' AS k) q
$fn$;
REVOKE ALL ON FUNCTION private.d10_content_rules_version_v1(), private.d10_lexin_pair_accepted_v1(text, jsonb, text, text, text, text) FROM PUBLIC;
DO $patch$
DECLARE r record; d text; a text := $x$c.source = 'lexin' AND c.enrichment_evidence->'card_sense_check'->>'status' = 'accepted' AND c.enrichment_evidence->'card_sense_check' ? 'rules' AND c.enrichment_evidence->'card_sense_check'->>'card_translation' = c.basis_value$x$; b text := $x$private.d10_lexin_pair_accepted_v1(c.source, c.enrichment_evidence, c.example_text, c.translation_uk, c.basis_value, c.basis_sense_ref)$x$;
BEGIN
  FOR r IN SELECT * FROM (VALUES ('private.d10_canonical_examples_v2(uuid[])', '4de02d7ceffb68cd7adf5656b0ff4666'),
    ('public.get_lexeme360_examples_v1(uuid[],uuid[])', 'c3f840f0aa5b6590d799dd07c1069066')) v(f, base) LOOP
    IF (SELECT md5(replace(p.prosrc, E'\r', '')) FROM pg_proc p WHERE p.oid = r.f::regprocedure) IS DISTINCT FROM r.base THEN RAISE EXCEPTION 'C1218_04_BASELINE_DIFFERS %', r.f; END IF;
    d := replace(pg_get_functiondef(r.f::regprocedure), E'\r', '');
    IF length(d) - length(replace(d, a, '')) <> length(a) THEN RAISE EXCEPTION 'C1218_04_ANCHOR %', r.f; END IF;
    EXECUTE replace(d, a, b);
  END LOOP;
END $patch$;
COMMIT;
