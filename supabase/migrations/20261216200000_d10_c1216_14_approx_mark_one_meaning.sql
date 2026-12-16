-- C-1216-14 / M328 (user, 16.12.2026): the mark "≈" has ONE meaning - the AI translated without an explanation (part of speech
-- only); such cards are trained. An old translation the review did not confirm has its own warning (C-1216-13) and no "≈",
-- unless it is also one without an explanation. Apply AFTER C-1216-13 and the app update.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $patch$
DECLARE r record; v text;
BEGIN
  SELECT md5(replace(p.prosrc, E'\r', '')) INTO v FROM pg_proc p WHERE p.oid = 'public.get_lexeme_translation_approx_v1(uuid[])'::regprocedure;
  IF v IS DISTINCT FROM '445a44797c6d92fca30cd3f67580fda4' THEN RAISE EXCEPTION 'C1216_14_BASELINE_DIFFERS: %', v; END IF;
  v := replace(pg_get_functiondef('public.get_lexeme_translation_approx_v1(uuid[])'::regprocedure), E'\r', '');
  FOR r IN SELECT * FROM (VALUES
    ('= ''ai_reviewed_no_article'' OR t.enrichment_evidence ? ''g7_unconfirmed'')',
     '= ''ai_reviewed_no_article'')'),
    ('= ''ai_reviewed_no_definition'' OR t.enrichment_evidence ? ''g7_unconfirmed'')',
     '= ''ai_reviewed_no_definition'')')) AS w(old, new) LOOP
    IF length(v) - length(replace(v, r.old, '')) <> length(r.old) THEN RAISE EXCEPTION 'C1216_14_PLACE_NOT_FOUND: %', r.old; END IF;
    v := replace(v, r.old, r.new);
  END LOOP;
  EXECUTE v;
END $patch$;
COMMIT;
