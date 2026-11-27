-- 20261127190000_d10_publish_word_translations_v1 (C-1127, 27.11.2026, agreed with the external review: "old rows stay
-- until a successful write" - before the mass rewrite).
-- ai-enrichment-worker wrote a word's AI translation per language: delete the language's AI rows, then upsert row by row.
-- A failed upsert left the card without that translation, and uk could be new while en stayed old. Now the rows of both
-- languages come in one call and are replaced in ONE transaction: the AI rows (primary / expression_primary) of exactly
-- the languages in the call are deleted and the new rows inserted; any error -> nothing changes, the old rows stay.
-- Every row is checked: this card, no expression, source ai_fallback, uk / en, a translation text, an accepted review.
-- Rollback: drop the function (the worker then reports the missing function and writes nothing; redeploy the previous
-- ai-enrichment-worker to write the old way).
SET lock_timeout = '5s';
BEGIN;
DO $guard$
BEGIN
  IF to_regprocedure('public.d10_publish_word_translations_v1(uuid, jsonb)') IS NOT NULL THEN
    RAISE EXCEPTION 'C-1127: d10_publish_word_translations_v1 already exists - nothing changed';
  END IF;
END
$guard$;

CREATE FUNCTION public.d10_publish_word_translations_v1(p_lexeme_id uuid, p_rows jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog, public AS $f$
DECLARE v_langs text[]; v_n integer;
BEGIN
  IF p_lexeme_id IS NULL OR p_rows IS NULL OR jsonb_typeof(p_rows) <> 'array' OR jsonb_array_length(p_rows) = 0 THEN
    RAISE EXCEPTION 'WORD_TRANSLATIONS_REQUIRED';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_rows) r WHERE
       (r->>'lexeme_id') IS DISTINCT FROM p_lexeme_id::text OR (r->>'expression_id') IS NOT NULL
       OR (r->>'source') IS DISTINCT FROM 'ai_fallback' OR (r->>'language_code') NOT IN ('uk', 'en')
       OR nullif(btrim(r->>'translation'), '') IS NULL OR (r->>'translation_type') NOT IN ('primary', 'expression_primary')
       OR (r#>>'{enrichment_evidence,review,status}') IS DISTINCT FROM 'accepted') THEN
    RAISE EXCEPTION 'WORD_TRANSLATION_ROW_INVALID';
  END IF;
  PERFORM 1 FROM public.lexemes WHERE id = p_lexeme_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'LEXEME_NOT_FOUND'; END IF;
  SELECT array_agg(DISTINCT r->>'language_code') INTO v_langs FROM jsonb_array_elements(p_rows) r;
  DELETE FROM public.entity_translations t
  WHERE t.lexeme_id = p_lexeme_id AND t.expression_id IS NULL AND t.source = 'ai_fallback'
    AND t.translation_type IN ('primary', 'expression_primary') AND t.language_code = ANY (v_langs);
  INSERT INTO public.entity_translations (lexeme_id, expression_id, language_code, translation, translation_type,
    translation_rank, source, source_pos, enrichment_evidence, confidence, notes, updated_at)
  SELECT r.lexeme_id, NULL, r.language_code, btrim(r.translation), r.translation_type, r.translation_rank, r.source,
    r.source_pos, r.enrichment_evidence, r.confidence, r.notes, now()
  FROM jsonb_populate_recordset(NULL::public.entity_translations, p_rows) r;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'written', v_n, 'languages', to_jsonb(v_langs));
END
$f$;
REVOKE ALL ON FUNCTION public.d10_publish_word_translations_v1(uuid, jsonb) FROM PUBLIC;
DO $g$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_publish_word_translations_v1(uuid, jsonb) FROM anon, authenticated';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_publish_word_translations_v1(uuid, jsonb) TO service_role';
  END IF;
END $g$;
COMMIT;
