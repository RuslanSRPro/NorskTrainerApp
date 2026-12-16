-- C-1216-13 / M327 (decided 16.12.2026): a refusal of the old translation AND of the new one no longer removes the old
-- one. It stays with the mark g7_unconfirmed, is listed in the problem words with its own reason and is not trained
-- (the app reads get_lexeme_translation_unconfirmed_v1) until an accepted translation replaces or confirms it: every
-- publication writes a new evidence, so the mark disappears by itself. Apply BEFORE the workers.
BEGIN;
SET LOCAL lock_timeout = '5s';

-- the marked translation the card shows: rank 1, and no translation of a dictionary in the same language
CREATE FUNCTION private.d10_unconfirmed_translation_v1(p_ids uuid[]) RETURNS TABLE(lexeme_id uuid, language_code text, detail text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  WITH t AS MATERIALIZED (
    SELECT a.lexeme_id AS card, a.language_code, a.translation, a.source, a.translation_rank, a.enrichment_evidence AS ev
    FROM public.entity_translations a
    WHERE a.lexeme_id = ANY (p_ids) AND a.expression_id IS NULL AND a.language_code IN ('uk', 'en')
      AND a.translation_type IN ('primary', 'expression_primary') AND nullif(btrim(a.translation), '') IS NOT NULL
    UNION ALL
    SELECT x.lexeme_id, b.language_code, b.translation, b.source, b.translation_rank, b.enrichment_evidence
    FROM public.expression_catalog x JOIN public.entity_translations b ON b.expression_id = x.id
    WHERE x.lexeme_id = ANY (p_ids) AND b.lexeme_id IS NULL AND b.language_code IN ('uk', 'en')
      AND b.translation_type IN ('primary', 'expression_primary') AND nullif(btrim(b.translation), '') IS NOT NULL)
  SELECT t.card, t.language_code, min('«' || t.translation || '» - ' || left(coalesce(t.ev #>> '{g7_unconfirmed,reason}', ''), 300))
  FROM t
  WHERE t.source = 'ai_fallback' AND coalesce(t.translation_rank, 1) = 1 AND jsonb_typeof(t.ev -> 'g7_unconfirmed') = 'object'
    AND NOT EXISTS (SELECT 1 FROM t o WHERE o.card = t.card AND o.language_code = t.language_code AND o.source IS DISTINCT FROM 'ai_fallback')
  GROUP BY t.card, t.language_code;
$fn$;
REVOKE ALL ON FUNCTION private.d10_unconfirmed_translation_v1(uuid[]) FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.get_lexeme_translation_unconfirmed_v1(p_lexeme_ids uuid[]) RETURNS TABLE(lexeme_id uuid, language_code text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT u.lexeme_id, u.language_code FROM private.d10_unconfirmed_translation_v1(coalesce(p_lexeme_ids, '{}'::uuid[])) u;
$fn$;
REVOKE ALL ON FUNCTION public.get_lexeme_translation_unconfirmed_v1(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_lexeme_translation_unconfirmed_v1(uuid[]) TO anon, authenticated, service_role;

-- the mark: the same guard as the retirement (the basis and the refused content are unchanged). updated_at stays: a mark
-- is not a translation written by the job.
CREATE FUNCTION public.d10_mark_old_translation_unconfirmed_guarded_v1(p_lexeme_id uuid, p_expression_id uuid, p_job_id uuid,
  p_ids uuid[], p_reason text, p_manifest jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_n integer;
BEGIN
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'INTERNAL_SERVICE_AUTH_REQUIRED'; END IF;
  IF (p_lexeme_id IS NULL AND p_expression_id IS NULL) OR coalesce(cardinality(p_ids), 0) = 0 THEN
    RAISE EXCEPTION 'C121613_TARGET_REQUIRED'; END IF;
  IF jsonb_typeof(p_manifest) IS DISTINCT FROM 'array' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_manifest) x
      WHERE x ->> 'kind' = 'card_ai_content' AND (CASE WHEN p_expression_id IS NOT NULL
        THEN x -> 'args' ->> 'expression_id' = p_expression_id::text ELSE x -> 'args' ->> 'lexeme_id' = p_lexeme_id::text END)) THEN
    RAISE EXCEPTION 'AI_BASIS_MANIFEST_REQUIRED: the AI content the refusal concerned was not read'; END IF;
  PERFORM private.d10_basis_guard_v1(p_manifest, false);
  UPDATE public.entity_translations t
  SET enrichment_evidence = coalesce(t.enrichment_evidence, '{}'::jsonb) || jsonb_build_object('g7_unconfirmed',
    jsonb_build_object('reason', left(coalesce(p_reason, ''), 500), 'at', now(), 'job_id', p_job_id))
  WHERE t.id = ANY (p_ids) AND lower(coalesce(t.source, '')) = 'ai_fallback'
    AND (CASE WHEN p_expression_id IS NOT NULL THEN t.expression_id = p_expression_id
              ELSE t.lexeme_id = p_lexeme_id AND t.expression_id IS NULL END);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> (SELECT count(DISTINCT i) FROM unnest(p_ids) i) THEN RAISE EXCEPTION 'C121613_ROWS_DIFFER: % marked', v_n; END IF;
  RETURN jsonb_build_object('ok', true, 'marked', v_n,
    'refreshed', private.d10_basis_refreshed_v1(p_manifest, p_lexeme_id, p_expression_id));
END $fn$;
REVOKE ALL ON FUNCTION public.d10_mark_old_translation_unconfirmed_guarded_v1(uuid, uuid, uuid, uuid[], text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_mark_old_translation_unconfirmed_guarded_v1(uuid, uuid, uuid, uuid[], text, jsonb) TO service_role;

-- three existing functions get one addition each; the live body is checked first, every place must be there exactly once (the join
-- first: every step leaves a valid function)
DO $patch$
DECLARE r record; v text; n text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.d10_problem_cards_chunk_v3(uuid[])', 'fd44f4b487cbbbefb38d4b86ff251073',
     E' LEFT JOIN private.d10_english_conflict_v1(p_ids) ec ON ec.lexeme_id=c.id',
     E' LEFT JOIN private.d10_english_conflict_v1(p_ids) ec ON ec.lexeme_id=c.id\n -- C-1216-13: an old translation the review did not confirm\n LEFT JOIN (SELECT DISTINCT u.lexeme_id card FROM private.d10_unconfirmed_translation_v1(p_ids) u) un ON un.card=c.id'),
    ('private.d10_problem_cards_chunk_v3(uuid[])', NULL,
     E'coalesce(r.reason, CASE WHEN ec.lexeme_id IS NOT NULL THEN ''english_other_sense'' END) review_reason',
     E'CASE WHEN un.card IS NOT NULL THEN ''old_translation_unconfirmed'' ELSE coalesce(r.reason, CASE WHEN ec.lexeme_id IS NOT NULL THEN ''english_other_sense'' END) END review_reason'),
    ('private.d10_problem_cards_chunk_v3(uuid[])', NULL,
     E'c.untranslated_sentences OR ec.lexeme_id IS NOT NULL)',
     E'c.untranslated_sentences OR ec.lexeme_id IS NOT NULL OR un.card IS NOT NULL)'),
    ('private.d10_problem_card_is_old_v1(private.d10_problem_cards_cache_v1)', '7476d3471e6bf4e20e68cf4e78deed09',
     E'coalesce(c.review_reason,'''') = ''english_other_sense''',
     E'coalesce(c.review_reason,'''') IN (''english_other_sense'', ''old_translation_unconfirmed'')'),
    ('public.get_job_problem_items_v2(uuid)', '3ef0e5a6782c55a536bf576993a70dc7',
     E'    JOIN public.lexemes l ON l.id = ec.lexeme_id),',
     E'    JOIN public.lexemes l ON l.id = ec.lexeme_id\n    UNION ALL\n    -- C-1216-13: the old translation stays, not confirmed\n    SELECT l.lemma, CASE WHEN l.pos = ''expression'' THEN ''expression'' ELSE ''word'' END, ''old_translation_unconfirmed'',\n      string_agg(u.detail, ''; '' ORDER BY u.language_code DESC), l.id\n    FROM private.d10_unconfirmed_translation_v1(ARRAY(\n      SELECT DISTINCT coalesce(i.lexeme_id, e.lexeme_id) FROM public.lexeme_processing_items i\n      LEFT JOIN public.expression_catalog e ON e.id = i.expression_id\n      WHERE i.job_id = p_job_id AND coalesce(i.lexeme_id, e.lexeme_id) IS NOT NULL)) u\n    JOIN public.lexemes l ON l.id = u.lexeme_id GROUP BY l.id, l.lemma, l.pos),')
    ) AS w(f, expected, old, new) LOOP
    SELECT replace(pg_get_functiondef(r.f::regprocedure), E'\r', '') INTO v;
    IF r.expected IS NOT NULL THEN
      SELECT md5(replace(p.prosrc, E'\r', '')) INTO n FROM pg_proc p WHERE p.oid = r.f::regprocedure;
      IF n IS DISTINCT FROM r.expected THEN RAISE EXCEPTION 'C1216_13_BASELINE_DIFFERS: % %', r.f, n; END IF;
    END IF;
    IF (length(v) - length(replace(v, r.old, ''))) <> length(r.old) THEN RAISE EXCEPTION 'C1216_13_PLACE_NOT_FOUND: % %', r.f, left(r.old, 60); END IF;
    EXECUTE replace(v, r.old, r.new);
  END LOOP;
END $patch$;

-- the cards marked before today appear in the list now, not after the nightly pass
SELECT private.d10_problem_cards_apply_v1(ARRAY(
  SELECT DISTINCT coalesce(t.lexeme_id, e.lexeme_id) FROM public.entity_translations t
  LEFT JOIN public.expression_catalog e ON e.id = t.expression_id
  WHERE t.enrichment_evidence ? 'g7_unconfirmed' AND coalesce(t.lexeme_id, e.lexeme_id) IS NOT NULL)) AS problem_rows_changed;
COMMIT;
