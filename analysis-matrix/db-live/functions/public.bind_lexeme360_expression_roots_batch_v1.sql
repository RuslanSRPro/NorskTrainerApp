-- live definition (pg_get_functiondef), overloads: 1

-- args: p_expression_ids uuid[], p_parent_article_id bigint, p_dictionary_code text, p_parent_lemma text
CREATE OR REPLACE FUNCTION public.bind_lexeme360_expression_roots_batch_v1(p_expression_ids uuid[], p_parent_article_id bigint, p_dictionary_code text, p_parent_lemma text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  resolved_root_id uuid;
  resolved_pos text;
  requested_count integer;
  changed_binding_count integer;
BEGIN
  requested_count := (SELECT count(DISTINCT id) FROM unnest(p_expression_ids) AS requested(id));
  IF requested_count IS NULL OR requested_count < 1 OR requested_count > 500
     OR p_parent_article_id IS NULL OR p_parent_article_id <= 0
     OR nullif(btrim(p_parent_lemma), '') IS NULL
     OR p_dictionary_code IS NULL
     OR lower(btrim(p_dictionary_code)) NOT IN ('bm', 'nn') THEN
    RAISE EXCEPTION 'INVALID_BATCH_BINDING_IDENTITY';
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_expression_ids) AS requested(id) WHERE id IS NULL) THEN
    RAISE EXCEPTION 'NULL_EXPRESSION_ID';
  END IF;

  SELECT min(alias.lexeme_id::text)::uuid, min(alias.pos)
  INTO resolved_root_id, resolved_pos
  FROM public.lexeme_headword_aliases_v2 alias
  WHERE alias.dictionary_code = lower(btrim(p_dictionary_code))
    AND alias.article_id = p_parent_article_id
    AND alias.normalized_headword =
      private.normalize_lexeme360_root_v1(p_parent_lemma)
    AND alias.is_active
  HAVING count(DISTINCT alias.lexeme_id) = 1;
  IF resolved_root_id IS NULL THEN RETURN NULL; END IF;

  IF EXISTS (
    SELECT 1 FROM (SELECT DISTINCT id FROM unnest(p_expression_ids) AS ids(id)) requested
    WHERE NOT EXISTS (
      SELECT 1 FROM public.ordbokene_expression_candidates candidate
      WHERE candidate.promoted_expression_id = requested.id
        AND candidate.parent_article_id = p_parent_article_id
        AND lower(candidate.parent_dictionary_code) = lower(btrim(p_dictionary_code))
        AND private.normalize_lexeme360_root_v1(candidate.parent_lemma) =
            private.normalize_lexeme360_root_v1(p_parent_lemma)
        AND candidate.status IN ('promoted', 'duplicate')
    )
  ) THEN RAISE EXCEPTION 'EXPRESSION_PARENT_ARTICLE_MISMATCH'; END IF;

  -- Lock existing catalog identities until binding completes. Never report
  -- a root for an expression that was skipped or concurrently deleted.
  PERFORM cat.id FROM public.expression_catalog cat
  WHERE cat.id = ANY(p_expression_ids) ORDER BY cat.id FOR KEY SHARE;
  IF EXISTS (
    SELECT 1 FROM unnest(p_expression_ids) requested(id)
    WHERE NOT EXISTS (SELECT 1 FROM public.expression_catalog cat
                      WHERE cat.id = requested.id)
  ) THEN RAISE EXCEPTION 'EXPRESSION_CATALOG_ID_MISSING'; END IF;

  INSERT INTO private.lexeme360_expression_roots_v1 AS binding (
    expression_id, root_lexeme_id, source_kind, dictionary_code,
    source_article_id, source_pos, evidence, updated_at
  )
  SELECT requested.id, resolved_root_id, 'ordbokene_parent_article',
    lower(btrim(p_dictionary_code)), p_parent_article_id, resolved_pos,
    jsonb_build_object('resolver', 'lexeme_headword_aliases_v2',
      'policy', 'exact_article_headword_identity'), clock_timestamp()
  FROM (SELECT DISTINCT id FROM unnest(p_expression_ids) AS ids(id)) requested
  WHERE true
  ON CONFLICT (expression_id, root_lexeme_id) DO UPDATE SET
    source_kind = excluded.source_kind,
    dictionary_code = excluded.dictionary_code,
    source_article_id = excluded.source_article_id,
    source_pos = excluded.source_pos,
    evidence = excluded.evidence,
    updated_at = excluded.updated_at
  WHERE (binding.source_kind, binding.dictionary_code,
         binding.source_article_id, binding.source_pos, binding.evidence)
    IS DISTINCT FROM
        (excluded.source_kind, excluded.dictionary_code,
         excluded.source_article_id, excluded.source_pos, excluded.evidence);

  GET DIAGNOSTICS changed_binding_count = ROW_COUNT;
  IF changed_binding_count = 0 THEN
    PERFORM private.refresh_lexeme360_binding_set_v1(
      ARRAY[resolved_root_id], p_expression_ids
    );
  END IF;

  RETURN resolved_root_id;
END;
$function$
