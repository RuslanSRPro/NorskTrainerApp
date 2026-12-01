-- 20261201190000_d10_c1201_05_class_fixes_v1.sql  (C-1201-05, agreed 01.12.2026)
-- v2 (844): the final check no longer calls the 360 function for every expression card (upstream timeout of 840).
-- Server part of the five class fixes after job 087f2713 (TS part in the same package):
--  1. 360: the opened card is not a member of its own family - get_lexeme360_ready_expressions_v2,
--     get_lexeme360_candidate_display_v1 and the counter calculation private.lexeme360_calc_v1 skip the expression
--     whose card IS the card asked about (query 839: 1736 expression cards listed themselves). All counters of
--     expression cards are queued for recalculation (the existing drain does it in portions).
--  2. Problem list (get_job_problem_items_v1):
--     a) a word/expression AI call cut by the caller timeout (retryable_batch_error) whose card got its translation
--        later in the same job is not a problem any more - the same rule as for no_data since C-1113-23 (fremst);
--     b) a reference card (function_word_pos_reference, training optional) without a Ukrainian translation is
--        listed as no_translation (decision 01.12: shown; such a card never appears in training without it).
--  3. bare conjunction (6cd373bf...): created on a false Lexin "conjunction" (Ukrainian category label, fixed in the
--     Lexin adapter); Lexin has only the subjunction entry 310. The card is excluded (reversible, nothing deleted,
--     the row is backed up); the subjunction card stays.
-- Every function change: exact anchors must match exactly once, else nothing changes (RAISE); the old definition is
-- backed up; a repeated run is a no-op (marker C-1201-05).
SET lock_timeout='5s'; SET statement_timeout='60s';
CREATE TABLE IF NOT EXISTS private.d10_c120105_backup_v1(key text PRIMARY KEY, payload jsonb NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE private.d10_c120105_backup_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_c120105_backup_v1 FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.d10_c120105_patch_v1(p_signature text, p_edits text[][])
RETURNS void LANGUAGE plpgsql SET search_path TO pg_catalog, public, private AS $p$
DECLARE d text; n integer; i integer;
BEGIN
  d := replace(pg_get_functiondef(p_signature::regprocedure), chr(13), '');
  IF position('C-1201-05' in d) > 0 THEN RETURN; END IF;
  INSERT INTO private.d10_c120105_backup_v1(key, payload) VALUES ('function:' || p_signature, jsonb_build_object('definition', d))
  ON CONFLICT DO NOTHING;
  FOR i IN 1 .. array_length(p_edits, 1) LOOP
    SELECT count(*) INTO n FROM regexp_matches(d, p_edits[i][1], 'g');
    IF n <> 1 THEN RAISE EXCEPTION 'C120105_ANCHOR_%_%_MATCHES_%', p_signature, i, n; END IF;
    d := regexp_replace(d, p_edits[i][1], p_edits[i][2]);
  END LOOP;
  EXECUTE d;
END $p$;
REVOKE ALL ON FUNCTION private.d10_c120105_patch_v1(text, text[][]) FROM PUBLIC, anon, authenticated;

-- 1a. ready family list
SELECT private.d10_c120105_patch_v1('public.get_lexeme360_ready_expressions_v2(uuid)', ARRAY[
  ARRAY['where(\s+)expression\.verification_status(\s+)in(\s*)\(',
        'where /* C-1201-05: never the opened card itself */ expression.lexeme_id is distinct from p_lexeme_id\1and expression.verification_status\2in\3(']
]);
-- 1b. candidate display
SELECT private.d10_c120105_patch_v1('public.get_lexeme360_candidate_display_v1(uuid)', ARRAY[
  ARRAY['(JOIN\s+public\.expression_catalog\s+e\s+ON\s+e\.id\s*=\s*c\.id)',
        '\1 /* C-1201-05: never the opened card itself */ WHERE e.lexeme_id IS DISTINCT FROM p_lexeme_id']
]);
-- 1c. counters
SELECT private.d10_c120105_patch_v1('private.lexeme360_calc_v1(uuid[])', ARRAY[
  ARRAY['expression\.id AS expression_id,',
        'expression.id AS expression_id, expression.lexeme_id AS target_lexeme_id, /* C-1201-05 */'],
  ARRAY['ON flags\.root_lexeme_id = family\.root_lexeme_id',
        'ON flags.root_lexeme_id = family.root_lexeme_id AND flags.target_lexeme_id IS DISTINCT FROM affected.id']
]);
-- 1d. recalculate the counters of every expression card (the drain processes the queue in portions)
SELECT private.lexeme360_enqueue_v1(array_agg(l.id), 'C-1201-05 self-membership')
FROM public.lexemes l
WHERE l.pos = 'expression' AND (coalesce(l.lexeme360_ready_count, 0) > 0 OR coalesce(l.lexeme360_candidate_count, 0) > 0);

-- 2. problem list
SELECT private.d10_c120105_patch_v1('public.get_job_problem_items_v1(uuid)', ARRAY[
  ARRAY['    AND NOT \(s\.status = ''no_data'' AND EXISTS \(',
        E'    -- C-1201-05: also an AI call cut by the caller timeout whose card got its translation later in this job\n    AND NOT ((s.status = ''no_data'' OR (s.status = ''failed'' AND s.outcome_code = ''retryable_batch_error''\n             AND s.chain IN (''authoritative_ai_fallback'', ''expression_ai_fallback''))) AND EXISTS ('],
  ARRAY['  RETURN QUERY SELECT DISTINCT o\.lemma, o\.kind, o\.reason, o\.detail, o\.lexeme_id FROM d10_jp_out o',
        E'  -- C-1201-05 (decision 01.12): a reference card (training optional) without a Ukrainian translation is shown\n  INSERT INTO d10_jp_out\n  SELECT DISTINCT it.lemma, ''word'', ''no_translation'', ''reference card: training optional, no Ukrainian translation'', l.id\n  FROM d10_jp_items it JOIN public.lexemes l ON l.id = it.card\n  WHERE it.stage <> ''admission_gate'' AND l.dictionary_exclusion_reason = ''function_word_pos_reference''\n    AND coalesce(l.dictionary_status, ''active'') = ''active''\n    AND NOT EXISTS (SELECT 1 FROM public.entity_translations t WHERE t.lexeme_id = l.id AND t.language_code = ''uk''\n                    AND nullif(btrim(t.translation), '''') IS NOT NULL)\n    AND NOT EXISTS (SELECT 1 FROM d10_jp_out o WHERE o.lexeme_id = l.id AND o.reason = ''no_translation'');\n\n  RETURN QUERY SELECT DISTINCT o.lemma, o.kind, o.reason, o.detail, o.lexeme_id FROM d10_jp_out o']
]);

-- 3. the false bare conjunction card: excluded, reversible
INSERT INTO private.d10_c120105_backup_v1(key, payload)
SELECT 'lexeme:' || l.id, to_jsonb(l) FROM public.lexemes l
WHERE l.id = '6cd373bf-72d4-4502-8d15-ce33b7c73417'::uuid
ON CONFLICT DO NOTHING;
UPDATE public.lexemes SET dictionary_status = 'excluded',
  dictionary_exclusion_reason = 'c1201_05_false_lexin_conjunction', updated_at = now()
WHERE id = '6cd373bf-72d4-4502-8d15-ce33b7c73417'::uuid AND lemma = 'bare' AND pos = 'conjunction'
  AND coalesce(dictionary_status, 'active') = 'active';

DROP FUNCTION private.d10_c120105_patch_v1(text, text[][]);

-- Check (read-only, light): every patched function carries the marker; the bare conjunction card is excluded
SELECT 'patched functions' AS part, string_agg(p.proname, ', ' ORDER BY p.proname) AS detail
FROM pg_proc p WHERE p.proname IN ('get_lexeme360_ready_expressions_v2', 'get_lexeme360_candidate_display_v1', 'lexeme360_calc_v1', 'get_job_problem_items_v1')
  AND position('C-1201-05' in p.prosrc) > 0
UNION ALL
SELECT 'bare cards', string_agg(l.pos || ':' || coalesce(l.dictionary_status, 'active'), ', ' ORDER BY l.pos)
FROM public.lexemes l WHERE l.lemma = 'bare';
