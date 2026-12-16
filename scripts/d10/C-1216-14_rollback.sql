-- rollback of C-1216-14 (20261216200000)
BEGIN;
DO $patch$
DECLARE r record; v text;
BEGIN
  v := replace(pg_get_functiondef('public.get_lexeme_translation_approx_v1(uuid[])'::regprocedure), E'\r', '');
  FOR r IN SELECT * FROM (VALUES
    ('= ''ai_reviewed_no_article'')',
     '= ''ai_reviewed_no_article'' OR t.enrichment_evidence ? ''g7_unconfirmed'')'),
    ('= ''ai_reviewed_no_definition'')',
     '= ''ai_reviewed_no_definition'' OR t.enrichment_evidence ? ''g7_unconfirmed'')')) AS w(old, new) LOOP
    IF length(v) - length(replace(v, r.old, '')) <> length(r.old) THEN RAISE EXCEPTION 'C1216_14_PLACE_NOT_FOUND: %', r.old; END IF;
    v := replace(v, r.old, r.new);
  END LOOP;
  EXECUTE v;
END $patch$;
COMMIT;
