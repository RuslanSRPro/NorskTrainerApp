-- M300. Both replacements are atomic. No content rewrite.
DO $migration$
DECLARE
  fn regprocedure;
  body text;
  ddl text;
  a text;
  b text;
BEGIN

  fn := 'public.d10_publish_expression_enrichment_v5(uuid,jsonb,jsonb)'::regprocedure;
  SELECT replace(prosrc, chr(13), ''), replace(pg_get_functiondef(oid), chr(13), '')
    INTO STRICT body, ddl FROM pg_proc WHERE oid = fn;
  IF md5(body) <> 'c809b81388363c4e7ce537e1f36dcbc2' THEN
    RAISE EXCEPTION 'M300 unexpected body for %', fn;
  END IF;
  a := replace($old$DELETE FROM public.entity_translations WHERE expression_id = p_expression_id AND source = 'ai_fallback'
    AND language_code = ANY (v_langs) AND translation_type IN ('primary', 'expression_primary');$old$, chr(13), '');
  b := replace($new$DELETE FROM public.entity_translations WHERE expression_id = p_expression_id AND source = 'ai_fallback'
    AND language_code = ANY (v_langs) AND translation_type IN ('primary', 'expression_primary')
    AND NOT (
      jsonb_array_length(p_translations) = 1
      AND coalesce((p_translations -> 0 ->> 'translation_rank')::integer, 1) = 1
      AND translation_rank IS NOT DISTINCT FROM 2
      AND (enrichment_evidence #>> '{review,status}') IS NOT DISTINCT FROM 'accepted'
    );$new$, chr(13), '');
  IF array_length(string_to_array(ddl, a), 1) IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'M300 missing or repeated DELETE for %', fn;
  END IF;
  EXECUTE replace(ddl, a, b);
  IF (SELECT md5(replace(prosrc, chr(13), '')) FROM pg_proc WHERE oid = fn)
       IS DISTINCT FROM '5285787ecde26d194cfca340c1e25c63' THEN
    RAISE EXCEPTION 'M300 verification failed for %', fn;
  END IF;

  fn := 'public.d10_publish_word_translations_v1(uuid,jsonb)'::regprocedure;
  SELECT replace(prosrc, chr(13), ''), replace(pg_get_functiondef(oid), chr(13), '')
    INTO STRICT body, ddl FROM pg_proc WHERE oid = fn;
  IF md5(body) <> '568f4c344b39113b818a263405e29db0' THEN
    RAISE EXCEPTION 'M300 unexpected body for %', fn;
  END IF;
  a := replace($old$DELETE FROM public.entity_translations t
  WHERE t.lexeme_id = p_lexeme_id AND t.expression_id IS NULL AND t.source = 'ai_fallback'
    AND t.translation_type IN ('primary', 'expression_primary') AND t.language_code = ANY (v_langs);$old$, chr(13), '');
  b := replace($new$DELETE FROM public.entity_translations t
  WHERE t.lexeme_id = p_lexeme_id AND t.expression_id IS NULL AND t.source = 'ai_fallback'
    AND t.translation_type IN ('primary', 'expression_primary') AND t.language_code = ANY (v_langs)
    AND NOT (
      jsonb_array_length(p_rows) = 1
      AND coalesce((p_rows -> 0 ->> 'translation_rank')::integer, 1) = 1
      AND t.translation_rank IS NOT DISTINCT FROM 2
      AND (t.enrichment_evidence #>> '{review,status}') IS NOT DISTINCT FROM 'accepted'
    );$new$, chr(13), '');
  IF array_length(string_to_array(ddl, a), 1) IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'M300 missing or repeated DELETE for %', fn;
  END IF;
  EXECUTE replace(ddl, a, b);
  IF (SELECT md5(replace(prosrc, chr(13), '')) FROM pg_proc WHERE oid = fn)
       IS DISTINCT FROM '363a8c9b919c95809eea58bd7f95722c' THEN
    RAISE EXCEPTION 'M300 verification failed for %', fn;
  END IF;
END;
$migration$;
