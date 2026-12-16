-- C-1216-19 / M333 (D114), replaces 20261217110000 (never applied: pasted with Windows line ends its multi-line anchor was not
-- found). The line ends are taken out before the comparison.
-- an accepted AI example made for another variant of the SAME Lexin sense is shown while its highlighted
-- Ukrainian word is a form of the card's translation, or of its aspect partner listed in that sense. In doubt it stays hidden.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $check$
DECLARE v text;
BEGIN
  SELECT md5(replace(p.prosrc, E'\r', '')) INTO v FROM pg_proc p WHERE p.oid = 'private.d10_card_example_candidates_v1(uuid[])'::regprocedure;
  IF v IS DISTINCT FROM '0cf066bd299fc216d65fe72632b2b387' THEN RAISE EXCEPTION 'C1216_19_BASELINE_DIFFERS candidates: %', v; END IF;
END $check$;
-- the stem of one Ukrainian word («існувати» - «існу», «готовий» - «готов»); null for a phrase
CREATE FUNCTION private.d10_uk_stem_v1(p_text text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO 'pg_catalog' AS $fn$
  SELECT CASE WHEN w ~ '[[:space:]]' OR w !~ '^[[:alpha:]''’ʼ-]+$' THEN NULL
    ELSE regexp_replace(s, '^у(?=[^аеєиіїоуюяь''’ʼ-])', 'в') END
  FROM (SELECT w, CASE WHEN w ~ '(ува|юва)ти(ся|сь)?$' THEN regexp_replace(w, 'вати(ся|сь)?$', '')
      WHEN w ~ 'ти(ся|сь)?$' THEN regexp_replace(w, 'ти(ся|сь)?$', '')
      WHEN w ~ '[иі]й$' THEN regexp_replace(w, '[иі]й$', '') ELSE regexp_replace(w, '[аяоеьй]$', '') END AS s
    FROM (SELECT lower(btrim(regexp_replace(coalesce(p_text, ''), '[[:space:]]*\([^)]*\)', '', 'g'))) AS w) a) b
$fn$;
REVOKE ALL ON FUNCTION private.d10_uk_stem_v1(text) FROM PUBLIC;

-- an accepted AI example made for another variant of the same Lexin sense (entry + sense group) as the shown translation
CREATE FUNCTION private.d10_example_same_lexin_sense_v1(p_card uuid, p_basis_id uuid, p_value text, p_example text, p_translation text, p_evidence jsonb)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $fn$
  WITH a AS (SELECT p_evidence #> '{review,approved_proposal,answer}' AS answer, private.d10_uk_stem_v1(p_value) AS stem),
  v AS (SELECT t.translation, t.canonical_translation, private.d10_uk_stem_v1(t.translation) AS stem
    FROM public.entity_translations b JOIN public.entity_translations t ON t.lexeme_id = b.lexeme_id AND t.expression_id IS NULL AND t.source = 'lexin'
      AND t.language_code = b.language_code AND t.translation_type = b.translation_type AND t.source_entry_id = b.source_entry_id
      AND t.sense_rank IS NOT DISTINCT FROM b.sense_rank
    WHERE b.id = p_basis_id AND b.source = 'lexin' AND b.language_code = 'uk' AND b.lexeme_id = p_card)
  SELECT coalesce((SELECT p_evidence #>> '{review,status}' = 'accepted'
      -- the same part of speech, and the verdict is about exactly this text
      AND p_evidence #>> '{review,approved_proposal,context,pos}' = (SELECT l.pos FROM public.lexemes l WHERE l.id = p_card)
      AND a.answer ->> 'example_nb' = p_example AND a.answer ->> 'example_translation_ua' = p_translation
      -- the approved translation is a variant of this very sense
      AND EXISTS (SELECT 1 FROM v WHERE btrim(a.answer #>> '{translation_ua,0}') IN (btrim(v.translation), btrim(v.canonical_translation)))
      -- the highlighted word is a form of the card's translation, or of its aspect partner listed in the sense
      AND length(a.stem) >= 4 AND jsonb_typeof(a.answer -> 'example_highlights_uk') = 'array'
      AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(a.answer -> 'example_highlights_uk') = 'array' THEN a.answer -> 'example_highlights_uk' ELSE '[]'::jsonb END) h
        JOIN v ON position(a.stem IN v.stem) > 0
        WHERE h !~ '[[:space:]]' AND starts_with(regexp_replace(lower(h), '^у(?=[^аеєиіїоуюяь''’ʼ-])', 'в'), v.stem))
    FROM a), false)
$fn$;
REVOKE ALL ON FUNCTION private.d10_example_same_lexin_sense_v1(uuid, uuid, text, text, text, jsonb) FROM PUBLIC;

DO $patch$
DECLARE d text; a text; b text;
BEGIN
  d := pg_get_functiondef('private.d10_card_example_candidates_v1(uuid[])'::regprocedure);
  a := $x$CASE basis.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END,'0'] = basis.value THEN 'own'
$x$;
  b := a || $x$        -- C-1216-18 (D114): made for another variant of the same Lexin sense, its sentence renders the shown translation
        WHEN e.source = 'ai_fallback' AND basis.source = 'lexin' AND basis.language_code = 'uk' AND basis.entry_id IS NOT NULL
             AND private.d10_example_same_lexin_sense_v1(scoped.id, basis.translation_id, basis.value, e.example_text, e.translation_uk, e.enrichment_evidence)
          THEN 'own'
$x$;
  d := replace(d, E'\r', ''); a := replace(a, E'\r', ''); b := replace(b, E'\r', '');
  IF (length(d) - length(replace(d, a, ''))) <> length(a) THEN RAISE EXCEPTION 'C1216_19_ANCHOR candidates'; END IF;
  EXECUTE replace(d, a, b);
END $patch$;
COMMIT;
