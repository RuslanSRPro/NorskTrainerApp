-- C-1216-07: gives sette pels back its AI translation and example retired by the audit 288a07b6 (backup rows 57, 58, 59).
-- Apply AFTER the workers of C-1216-07. A second run, or a card that has an AI translation again, changes nothing.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $do$
DECLARE e constant uuid := '4a1a4d19-bdd5-42c0-af13-a331aa5a0972'; n int; m int;
BEGIN
  IF (SELECT count(*) FROM private.d10_retired_ai_content_v1 WHERE id IN (57, 58, 59) AND expression_id = e AND reason = 'G7_OLD_AND_NEW_REFUSED') <> 3 THEN
    RAISE EXCEPTION 'C1216_07_BACKUP_DIFFERS'; END IF;
  IF EXISTS (SELECT 1 FROM public.entity_translations WHERE expression_id = e) OR EXISTS (SELECT 1 FROM public.entity_examples WHERE expression_id = e AND source = 'ai_fallback') THEN
    RAISE NOTICE 'C1216_07: the card has content, nothing restored'; RETURN; END IF;
  INSERT INTO public.entity_translations SELECT (jsonb_populate_record(NULL::public.entity_translations, r.row_data)).* FROM private.d10_retired_ai_content_v1 r WHERE r.id IN (57, 58);
  GET DIAGNOSTICS n = ROW_COUNT;
  INSERT INTO public.entity_examples SELECT (jsonb_populate_record(NULL::public.entity_examples, r.row_data)).* FROM private.d10_retired_ai_content_v1 r WHERE r.id = 59;
  GET DIAGNOSTICS m = ROW_COUNT;
  IF n <> 2 OR m <> 1 THEN RAISE EXCEPTION 'C1216_07_RESTORE_INCOMPLETE: % %', n, m; END IF;
END $do$;
COMMIT;
SELECT language_code, translation FROM public.entity_translations WHERE expression_id = '4a1a4d19-bdd5-42c0-af13-a331aa5a0972' ORDER BY 1;
