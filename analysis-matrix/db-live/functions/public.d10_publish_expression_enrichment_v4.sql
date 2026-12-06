-- live definition (pg_get_functiondef), overloads: 1

-- args: p_expression_id uuid, p_translations jsonb, p_example jsonb
CREATE OR REPLACE FUNCTION public.d10_publish_expression_enrichment_v4(p_expression_id uuid, p_translations jsonb, p_example jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE tr jsonb; v_uk integer; v_en integer;
BEGIN
  IF jsonb_typeof(p_translations) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'EXPRESSION_TRANSLATIONS_REQUIRED'; END IF;
  SELECT count(*) FILTER (WHERE x->>'language_code'='uk'), count(*) FILTER (WHERE x->>'language_code'='en')
    INTO v_uk, v_en FROM jsonb_array_elements(p_translations) x;
  IF v_uk NOT IN (1,2) OR v_uk <> v_en OR jsonb_array_length(p_translations) <> v_uk + v_en
    THEN RAISE EXCEPTION 'EXPRESSION_TRANSLATION_PAIRS_REQUIRED'; END IF;
  -- ranks 1..n, each once per language
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_translations) x
             GROUP BY x->>'language_code', coalesce((x->>'translation_rank')::int, 1) HAVING count(*) > 1)
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_translations) x
                WHERE coalesce((x->>'translation_rank')::int, 1) NOT BETWEEN 1 AND v_uk)
    THEN RAISE EXCEPTION 'EXPRESSION_TRANSLATION_RANKS_INVALID'; END IF;
  PERFORM 1 FROM public.expression_catalog WHERE id=p_expression_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'EXPRESSION_NOT_FOUND'; END IF;
  FOR tr IN SELECT value FROM jsonb_array_elements(p_translations) LOOP
    IF nullif(btrim(tr->>'translation'),'') IS NULL OR
       (tr#>>'{enrichment_evidence,expression_binding,expression_id}') IS DISTINCT FROM p_expression_id::text OR
       (tr#>>'{enrichment_evidence,expression_binding,translation}') IS DISTINCT FROM (tr->>'translation') OR
       (tr#>>'{enrichment_evidence,review,status}') IS DISTINCT FROM 'accepted' OR
       (tr#>>'{enrichment_evidence,expression_review_version}') IS DISTINCT FROM 'd10_expression_review_v2'
       THEN RAISE EXCEPTION 'EXPRESSION_TRANSLATION_REVIEW_REQUIRED'; END IF;
  END LOOP;
  IF p_example IS NOT NULL AND (nullif(btrim(p_example->>'example_text'),'') IS NULL OR nullif(btrim(p_example->>'translation_uk'),'') IS NULL OR
     (p_example#>>'{enrichment_evidence,expression_binding,expression_id}') IS DISTINCT FROM p_expression_id::text OR
     (p_example#>>'{enrichment_evidence,review,status}') IS DISTINCT FROM 'accepted' OR
     (p_example#>>'{enrichment_evidence,example_highlights,nb,text}') IS DISTINCT FROM (p_example->>'example_text') OR
     (p_example#>>'{enrichment_evidence,example_highlights,uk,text}') IS DISTINCT FROM (p_example->>'translation_uk')
     ) THEN RAISE EXCEPTION 'EXPRESSION_EXAMPLE_REVIEW_REQUIRED'; END IF;
  -- The translations (and the example, when given) commit together. Source-extracted rows remain intact.
  DELETE FROM public.entity_translations WHERE expression_id=p_expression_id AND source='ai_fallback'
    AND language_code IN ('uk','en') AND translation_type IN ('primary','expression_primary');
  IF p_example IS NOT NULL THEN
    DELETE FROM public.entity_examples WHERE expression_id=p_expression_id AND source='ai_fallback' AND language_code='nb';
  END IF;
  FOR tr IN SELECT value FROM jsonb_array_elements(p_translations) LOOP
    INSERT INTO public.entity_translations(expression_id,language_code,translation,translation_type,translation_rank,source,source_pos,confidence,enrichment_evidence,updated_at)
    VALUES(p_expression_id,tr->>'language_code',tr->>'translation','expression_primary',coalesce((tr->>'translation_rank')::int,1),
      'ai_fallback','expression',
      CASE WHEN tr#>>'{enrichment_evidence,status}'='ai_reviewed_no_definition' THEN 'low' ELSE 'medium' END,
      tr->'enrichment_evidence',now());
  END LOOP;
  IF p_example IS NOT NULL THEN
    INSERT INTO public.entity_examples(expression_id,language_code,example_text,translation_uk,source,source_type,enrichment_evidence,updated_at)
    VALUES(p_expression_id,'nb',p_example->>'example_text',p_example->>'translation_uk','ai_fallback','ai_example',p_example->'enrichment_evidence',now());
  END IF;
  RETURN jsonb_build_object('translations_written',jsonb_array_length(p_translations),'example_written',p_example IS NOT NULL);
END;
$function$
