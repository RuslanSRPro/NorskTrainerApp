-- 20261117240000_d10_publish_expression_example_v1.sql
-- C-1117-29 (agreed 17.11.2026): publish ONLY the example of an expression. Used when the review of old translations
-- (G7, C-1116-09) kept the expression's translations and only the example was generated: the publish functions v2-v4
-- always replace the translations too, so the example could not be written (AI_EXPRESSION_TRANSLATION_NOT_REVIEWED,
-- job aeb58bf8: 15 expressions of lyse / sette / vare). The example carries the same review binding as in v4 (same
-- checks); the translations are not touched. Source-extracted examples remain intact.
CREATE OR REPLACE FUNCTION public.d10_publish_expression_example_v1(p_expression_id uuid, p_example jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public' AS $$
BEGIN
  IF p_example IS NULL OR jsonb_typeof(p_example) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'EXPRESSION_EXAMPLE_REQUIRED'; END IF;
  IF nullif(btrim(p_example->>'example_text'),'') IS NULL OR nullif(btrim(p_example->>'translation_uk'),'') IS NULL OR
     (p_example#>>'{enrichment_evidence,expression_binding,expression_id}') IS DISTINCT FROM p_expression_id::text OR
     (p_example#>>'{enrichment_evidence,expression_binding,example_text}') IS DISTINCT FROM (p_example->>'example_text') OR
     (p_example#>>'{enrichment_evidence,review,status}') IS DISTINCT FROM 'accepted' OR
     (p_example#>>'{enrichment_evidence,expression_review_version}') IS DISTINCT FROM 'd10_expression_review_v2' OR
     (p_example#>>'{enrichment_evidence,example_highlights,nb,text}') IS DISTINCT FROM (p_example->>'example_text') OR
     (p_example#>>'{enrichment_evidence,example_highlights,uk,text}') IS DISTINCT FROM (p_example->>'translation_uk')
     THEN RAISE EXCEPTION 'EXPRESSION_EXAMPLE_REVIEW_REQUIRED'; END IF;
  PERFORM 1 FROM public.expression_catalog WHERE id = p_expression_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'EXPRESSION_NOT_FOUND'; END IF;
  DELETE FROM public.entity_examples WHERE expression_id = p_expression_id AND source = 'ai_fallback' AND language_code = 'nb';
  INSERT INTO public.entity_examples(expression_id,language_code,example_text,translation_uk,source,source_type,enrichment_evidence,updated_at)
  VALUES (p_expression_id,'nb',p_example->>'example_text',p_example->>'translation_uk','ai_fallback','ai_example',p_example->'enrichment_evidence',now());
  RETURN jsonb_build_object('translations_written', 0, 'example_written', true);
END;
$$;
REVOKE ALL ON FUNCTION public.d10_publish_expression_example_v1(uuid, jsonb) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.d10_publish_expression_example_v1(uuid, jsonb) FROM anon, authenticated';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.d10_publish_expression_example_v1(uuid, jsonb) TO service_role';
  END IF;
END $$;
