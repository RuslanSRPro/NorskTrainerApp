-- rollback of C-1216-13 (20261216190000). First deploy the previous ai-enrichment-worker. The marks on the rows stay (they
-- are harmless: the card shows "≈" as before).
BEGIN;
DO $patch$
DECLARE r record; v text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_job_problem_items_v2(uuid)',
     E'    JOIN public.lexemes l ON l.id = ec.lexeme_id\n    UNION ALL\n    -- C-1216-13: the old translation stays, not confirmed\n    SELECT l.lemma, CASE WHEN l.pos = ''expression'' THEN ''expression'' ELSE ''word'' END, ''old_translation_unconfirmed'',\n      string_agg(u.detail, ''; '' ORDER BY u.language_code DESC), l.id\n    FROM private.d10_unconfirmed_translation_v1(ARRAY(\n      SELECT DISTINCT coalesce(i.lexeme_id, e.lexeme_id) FROM public.lexeme_processing_items i\n      LEFT JOIN public.expression_catalog e ON e.id = i.expression_id\n      WHERE i.job_id = p_job_id AND coalesce(i.lexeme_id, e.lexeme_id) IS NOT NULL)) u\n    JOIN public.lexemes l ON l.id = u.lexeme_id GROUP BY l.id, l.lemma, l.pos),',
     E'    JOIN public.lexemes l ON l.id = ec.lexeme_id),'),
    ('private.d10_problem_card_is_old_v1(private.d10_problem_cards_cache_v1)',
     E'coalesce(c.review_reason,'''') IN (''english_other_sense'', ''old_translation_unconfirmed'')',
     E'coalesce(c.review_reason,'''') = ''english_other_sense'''),
    ('private.d10_problem_cards_chunk_v3(uuid[])',
     E'c.untranslated_sentences OR ec.lexeme_id IS NOT NULL OR un.card IS NOT NULL)',
     E'c.untranslated_sentences OR ec.lexeme_id IS NOT NULL)'),
    ('private.d10_problem_cards_chunk_v3(uuid[])',
     E'CASE WHEN un.card IS NOT NULL THEN ''old_translation_unconfirmed'' ELSE coalesce(r.reason, CASE WHEN ec.lexeme_id IS NOT NULL THEN ''english_other_sense'' END) END review_reason',
     E'coalesce(r.reason, CASE WHEN ec.lexeme_id IS NOT NULL THEN ''english_other_sense'' END) review_reason'),
    ('private.d10_problem_cards_chunk_v3(uuid[])',
     E' LEFT JOIN private.d10_english_conflict_v1(p_ids) ec ON ec.lexeme_id=c.id\n -- C-1216-13: an old translation the review did not confirm\n LEFT JOIN (SELECT DISTINCT u.lexeme_id card FROM private.d10_unconfirmed_translation_v1(p_ids) u) un ON un.card=c.id',
     E' LEFT JOIN private.d10_english_conflict_v1(p_ids) ec ON ec.lexeme_id=c.id')) AS w(f, old, new) LOOP
    SELECT replace(pg_get_functiondef(r.f::regprocedure), E'\r', '') INTO v;
    IF (length(v) - length(replace(v, r.old, ''))) <> length(r.old) THEN RAISE EXCEPTION 'C1216_13_ROLLBACK_PLACE_NOT_FOUND: %', r.f; END IF;
    EXECUTE replace(v, r.old, r.new);
  END LOOP;
END $patch$;
DROP FUNCTION public.d10_mark_old_translation_unconfirmed_guarded_v1(uuid, uuid, uuid, uuid[], text, jsonb);
DROP FUNCTION public.get_lexeme_translation_unconfirmed_v1(uuid[]);
DROP FUNCTION private.d10_unconfirmed_translation_v1(uuid[]);
COMMIT;
