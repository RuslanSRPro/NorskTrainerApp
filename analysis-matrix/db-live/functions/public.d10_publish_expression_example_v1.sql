-- live definition (pg_get_functiondef), overloads: 1

-- args: p_expression_id uuid, p_example jsonb
CREATE OR REPLACE FUNCTION public.d10_publish_expression_example_v1(p_expression_id uuid, p_example jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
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
$function$
