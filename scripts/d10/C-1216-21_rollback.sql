-- Rollback of 20261217130000 (C-1216-20 restore; this script is C-1216-21): only the two named rows, only while they still hold
-- exactly the restored text and the saved previous value. Anything else: an error, nothing is changed.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $back$
DECLARE v_n integer;
BEGIN
  UPDATE public.entity_translations t
  SET canonical_translation = t.canonicalization_metadata #>> '{previous,canonical_translation}',
      canonicalization_metadata = t.canonicalization_metadata #> '{previous,metadata}'
  FROM (VALUES ('d9a02286-bc5f-48a7-b2d7-b4d64a1a8520'::uuid, 'місце, звідки видно', 'звідки видно'),
               ('ee5b6413-ec2c-49b0-a177-f18f72fe7632'::uuid, 'ім''я, дане при хрещенні', 'ім''я')) AS w(id, full_text, cut_text)
  WHERE t.id = w.id AND t.source = 'ai_fallback' AND t.language_code = 'uk'
    AND t.translation = w.full_text AND t.canonical_translation = w.full_text
    AND t.canonicalization_metadata ->> 'version' = 'C-1216-20' AND t.canonicalization_metadata ->> 'method' = 'approved_text_restored'
    AND t.canonicalization_metadata ->> 'selected' = w.full_text
    AND t.canonicalization_metadata #>> '{previous,canonical_translation}' = w.cut_text
    AND jsonb_typeof(t.canonicalization_metadata #> '{previous,metadata}') = 'object';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 2 THEN RAISE EXCEPTION 'C1216_21_ROWS_DIFFER: % of 2, nothing changed', v_n; END IF;
END $back$;
COMMIT;
