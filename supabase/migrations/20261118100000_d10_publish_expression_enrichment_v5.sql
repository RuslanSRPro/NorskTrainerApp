-- 20261118100000_d10_publish_expression_enrichment_v5.sql
-- C-1118-03 (agreed 18.11.2026): an expression whose Ukrainian (or English) translation comes from Lexin / a manual
-- row gets no AI translation in that language (translation-paths E5; user rule of 13.11: Lexin present -> AI not
-- needed). Until now ai-enrichment-worker asked uk + en + example for every expression of the analysis, because the
-- publish functions v3 / v4 accept only both languages together (EXPRESSION_TWO_LANGUAGES_REQUIRED); so
-- «sitte med hendene i fanget» got the Lexin «сидіти склавши руки» and the same AI text a minute later.
-- New: public.d10_publish_expression_enrichment_v5(expression, translations, example):
--   * translations: 1-4 rows, language uk and/or en, at most 2 rows per language (two named senses, C-1116-20);
--   * the same review checks as v3 for every row and for the example;
--   * replaces ONLY the AI rows of the languages it writes (a Lexin / manual row is never touched; the AI rows of the
--     other language stay - ai-enrichment-worker removes AI rows of a language Lexin covers separately);
--   * the example (optional) as in v3; translation_rank from the row (1 or 2).
-- v3 / v4 are unchanged and stay in use for the two-language case.
-- A new function: no guard on an existing body. Re-running is harmless (CREATE OR REPLACE of the same text).
BEGIN;

CREATE OR REPLACE FUNCTION public.d10_publish_expression_enrichment_v5(
  p_expression_id uuid, p_translations jsonb, p_example jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public' AS $$
DECLARE tr jsonb; v_langs text[];
BEGIN
  IF jsonb_typeof(p_translations) IS DISTINCT FROM 'array' OR jsonb_array_length(p_translations) NOT BETWEEN 1 AND 4
    THEN RAISE EXCEPTION 'EXPRESSION_TRANSLATIONS_REQUIRED'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_translations) x
             WHERE coalesce(x->>'language_code', '') NOT IN ('uk', 'en'))
    THEN RAISE EXCEPTION 'EXPRESSION_LANGUAGE_INVALID'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_translations) x GROUP BY x->>'language_code' HAVING count(*) > 2)
    THEN RAISE EXCEPTION 'EXPRESSION_TOO_MANY_TRANSLATIONS'; END IF;
  SELECT array_agg(DISTINCT x->>'language_code') INTO v_langs FROM jsonb_array_elements(p_translations) x;
  PERFORM 1 FROM public.expression_catalog WHERE id = p_expression_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'EXPRESSION_NOT_FOUND'; END IF;
  FOR tr IN SELECT value FROM jsonb_array_elements(p_translations) LOOP
    IF nullif(btrim(tr->>'translation'), '') IS NULL OR
       coalesce((tr->>'translation_rank')::int, 1) NOT IN (1, 2) OR
       (tr#>>'{enrichment_evidence,expression_binding,expression_id}') IS DISTINCT FROM p_expression_id::text OR
       (tr#>>'{enrichment_evidence,expression_binding,translation}') IS DISTINCT FROM (tr->>'translation') OR
       (tr#>>'{enrichment_evidence,review,status}') IS DISTINCT FROM 'accepted' OR
       (tr#>>'{enrichment_evidence,expression_review_version}') IS DISTINCT FROM 'd10_expression_review_v2'
       THEN RAISE EXCEPTION 'EXPRESSION_TRANSLATION_REVIEW_REQUIRED'; END IF;
  END LOOP;
  IF p_example IS NOT NULL AND (nullif(btrim(p_example->>'example_text'), '') IS NULL OR
     nullif(btrim(p_example->>'translation_uk'), '') IS NULL OR
     (p_example#>>'{enrichment_evidence,expression_binding,expression_id}') IS DISTINCT FROM p_expression_id::text OR
     (p_example#>>'{enrichment_evidence,review,status}') IS DISTINCT FROM 'accepted' OR
     (p_example#>>'{enrichment_evidence,example_highlights,nb,text}') IS DISTINCT FROM (p_example->>'example_text') OR
     (p_example#>>'{enrichment_evidence,example_highlights,uk,text}') IS DISTINCT FROM (p_example->>'translation_uk')
     ) THEN RAISE EXCEPTION 'EXPRESSION_EXAMPLE_REVIEW_REQUIRED'; END IF;
  -- only the AI rows of the languages written; source rows (Lexin, manual) are never touched
  DELETE FROM public.entity_translations WHERE expression_id = p_expression_id AND source = 'ai_fallback'
    AND language_code = ANY (v_langs) AND translation_type IN ('primary', 'expression_primary');
  IF p_example IS NOT NULL THEN
    DELETE FROM public.entity_examples WHERE expression_id = p_expression_id AND source = 'ai_fallback' AND language_code = 'nb';
  END IF;
  FOR tr IN SELECT value FROM jsonb_array_elements(p_translations) LOOP
    INSERT INTO public.entity_translations(expression_id, language_code, translation, translation_type, translation_rank,
      source, source_pos, confidence, enrichment_evidence, updated_at)
    VALUES (p_expression_id, tr->>'language_code', tr->>'translation', 'expression_primary',
      coalesce((tr->>'translation_rank')::int, 1), 'ai_fallback', 'expression',
      CASE WHEN tr#>>'{enrichment_evidence,status}' = 'ai_reviewed_no_definition' THEN 'low' ELSE 'medium' END,
      tr->'enrichment_evidence', now());
  END LOOP;
  IF p_example IS NOT NULL THEN
    INSERT INTO public.entity_examples(expression_id, language_code, example_text, translation_uk, source, source_type,
      enrichment_evidence, updated_at)
    VALUES (p_expression_id, 'nb', p_example->>'example_text', p_example->>'translation_uk', 'ai_fallback', 'ai_example',
      p_example->'enrichment_evidence', now());
  END IF;
  RETURN jsonb_build_object('translations_written', jsonb_array_length(p_translations), 'languages', to_jsonb(v_langs),
    'example_written', p_example IS NOT NULL);
END;
$$;

REVOKE ALL ON FUNCTION public.d10_publish_expression_enrichment_v5(uuid, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_publish_expression_enrichment_v5(uuid, jsonb, jsonb) TO service_role;

COMMIT;

SELECT 'C-1118-03 ok: d10_publish_expression_enrichment_v5' AS result;
