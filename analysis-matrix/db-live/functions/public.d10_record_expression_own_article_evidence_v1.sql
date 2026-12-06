-- live definition (pg_get_functiondef), overloads: 1

-- args: p_check_id uuid
CREATE OR REPLACE FUNCTION public.d10_record_expression_own_article_evidence_v1(p_check_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_check record;
  v_expression_id uuid;
  v_article text;
  v_lemma text;
  v_evidence jsonb;
BEGIN
  SELECT sc.id, sc.job_id, sc.item_id, sc.evidence, sc.urls
    INTO v_check
  FROM public.lexeme_source_checks sc
  WHERE sc.id = p_check_id
    AND sc.source = 'Ordbokene' AND sc.query_type = 'expression'
    AND sc.status = 'done' AND sc.found IS TRUE
    AND sc.registered_entry IS TRUE AND sc.whole_unit_match IS TRUE
    AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
    AND sc.evidence->'raw_preview'->>'lookup_scope' = 'candidate_article';
  IF NOT FOUND THEN RETURN false; END IF;

  SELECT i.expression_id INTO v_expression_id
  FROM public.lexeme_processing_items i WHERE i.id = v_check.item_id;
  v_article := v_check.evidence->'raw_preview'->'article_ids'->>0;
  IF v_expression_id IS NULL OR v_article IS NULL OR v_article !~ '^[0-9]+$' THEN
    RETURN false;
  END IF;
  SELECT e.lemma INTO v_lemma FROM public.expression_catalog e WHERE e.id = v_expression_id;
  IF v_lemma IS NULL THEN RETURN false; END IF;

  v_evidence := jsonb_build_object(
    'kind', 'own_exact_expression_article',
    'dictionary_code', 'bm',
    'article_id', v_article::bigint,
    'parent_article_id', v_check.evidence->'raw_preview'->'parent_article_id',
    'parent_article_ids', v_check.evidence->'raw_preview'->'parent_article_ids',
    'canonical_lemma', v_check.evidence->'raw_preview'->>'canonical_lemma',
    'evidence_label', v_check.evidence->>'evidence_label',
    'job_id', v_check.job_id, 'item_id', v_check.item_id, 'check_id', v_check.id,
    'version', 'd10_expression_own_article_evidence_v1');

  -- One row per expression and article (lexeme_id is NULL, so the unique
  -- constraint cannot detect duplicates: check explicitly).
  UPDATE public.expression_source_evidence s
     SET evidence = v_evidence, updated_at = now()
   WHERE s.expression_id = v_expression_id AND s.lexeme_id IS NULL
     AND s.source = 'ordbokene' AND s.source_status = 'own_article'
     AND s.evidence->>'article_id' = v_article;
  IF NOT FOUND THEN
    INSERT INTO public.expression_source_evidence (
      expression_id, lexeme_id, source, source_status, surface_form,
      expression_text, evidence, urls)
    VALUES (v_expression_id, NULL, 'ordbokene', 'own_article', v_lemma,
      v_lemma, v_evidence,
      ARRAY['https://ord.uib.no/bm/article/' || v_article || '.json']);
  END IF;

  UPDATE public.expression_catalog e
     SET expression_review_status = 'verified', updated_at = now()
   WHERE e.id = v_expression_id
     AND e.ordbokene_status = 'sub_article'
     AND coalesce(e.expression_review_status, '') <> 'verified';
  RETURN true;
END;
$function$
