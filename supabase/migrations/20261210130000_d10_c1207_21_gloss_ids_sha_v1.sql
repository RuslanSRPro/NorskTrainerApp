-- C-1207-21 follow-up (review of 10.12.2026): the read naob_gloss_ids returned id, slug and current only - a gloss that
-- stays current when its address moves from snapshot A to snapshot B gave the same rows, the guarded publication then
-- recorded B as the reviewed snapshot (basis_snapshots) although the review read A. Now each row carries its snapshot
-- sha: a new snapshot under the same gloss changes the basis (AI_BASIS_CHANGED), as for naob_glosses.

CREATE OR REPLACE FUNCTION private.d10_basis_rows_v1(p_kind text, p_args jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE r jsonb; v_expr uuid; v_n integer;
BEGIN
  IF p_kind = 'expression_row' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'lemma', e.lemma, 'raw_sources', e.raw_sources,
      'verification_evidence', e.verification_evidence)), '[]'::jsonb) INTO r
    FROM public.expression_catalog e WHERE e.id = (p_args ->> 'id')::uuid;
  ELSIF p_kind = 'latest_check' THEN
    -- latestExpressionCheck: the items of the expression (more than 200 = explicit job scope required), the Ordbøkene
    -- check with the latest last_checked_at (ties: id)
    v_expr := (p_args ->> 'expression_id')::uuid;
    SELECT count(*) INTO v_n FROM (SELECT 1 FROM public.lexeme_processing_items i WHERE i.expression_id = v_expr LIMIT 201) z;
    IF v_n > 200 THEN RETURN jsonb_build_array(jsonb_build_object('history_limit', true)); END IF;
    SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO r FROM (
      SELECT jsonb_build_object('status', c.status, 'found', c.found, 'quality', c.quality, 'error_message', c.error_message,
        'error_code', c.error_code, 'registered_entry', c.registered_entry, 'whole_unit_match', c.whole_unit_match,
        'component_match', c.component_match, 'usage_match', c.usage_match, 'evidence', c.evidence) AS x
      FROM public.lexeme_source_checks c
      WHERE c.item_id IN (SELECT i.id FROM public.lexeme_processing_items i WHERE i.expression_id = v_expr) AND c.source = 'Ordbokene'
      ORDER BY c.last_checked_at DESC NULLS LAST, c.id LIMIT 1) z;
  ELSIF p_kind = 'naob_glosses' THEN
    -- the same rows as d10_naob_current_glosses_v1 (current rows of the latest publication of their address)
    SELECT coalesce(jsonb_agg(x ORDER BY o), '[]'::jsonb) INTO r FROM (
      SELECT jsonb_build_object('naob_slug', g.naob_slug, 'anchor_id', g.anchor_id, 'expression_lemma', g.expression_lemma,
        'gloss_text', g.gloss_text, 'gloss_type', g.gloss_type, 'context_label', g.context_label,
        'reference_slug', g.reference_slug, 'reference_anchor_id', g.reference_anchor_id,
        'source_html_sha256', g.source_html_sha256) AS x,
        row_number() OVER (ORDER BY g.naob_slug, g.anchor_id, g.gloss_index, g.id) AS o
      FROM public.naob_expression_glosses g
      WHERE g.stale_at IS NULL
        AND (p_args ->> 'gloss_type' IS NULL OR g.gloss_type = p_args ->> 'gloss_type')
        AND (private.d10_basis_text_array_v1(p_args -> 'lemmas') IS NULL OR lower(btrim(g.expression_lemma)) =
             ANY (SELECT lower(btrim(y)) FROM unnest(private.d10_basis_text_array_v1(p_args -> 'lemmas')) y))
        AND (private.d10_basis_text_array_v1(p_args -> 'slugs') IS NULL OR g.naob_slug = ANY (private.d10_basis_text_array_v1(p_args -> 'slugs')))
        AND (NOT coalesce((p_args ->> 'with_link')::boolean, false) OR g.reference_slug IS NOT NULL)
        AND NOT EXISTS (SELECT 1 FROM private.naob_gloss_publications_v1 p
                        WHERE p.slug = g.naob_slug AND p.source_html_sha256 IS DISTINCT FROM g.source_html_sha256)
      ORDER BY g.naob_slug, g.anchor_id, g.gloss_index, g.id
      LIMIT greatest(1, least(coalesce((p_args ->> 'limit')::integer, 100), 300))) z;
  ELSIF p_kind = 'naob_gloss_ids' THEN
    -- d10_naob_current_gloss_ids_v1, per requested id: its address and whether it is current
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'slug', g.naob_slug, 'source_html_sha256', g.source_html_sha256,
      'current', g.id IS NOT NULL AND g.stale_at IS NULL AND NOT EXISTS (SELECT 1 FROM private.naob_gloss_publications_v1 p
        WHERE p.slug = g.naob_slug AND p.source_html_sha256 IS DISTINCT FROM g.source_html_sha256)) ORDER BY q.id), '[]'::jsonb) INTO r
    FROM (SELECT DISTINCT y AS id FROM unnest(private.d10_basis_text_array_v1(p_args -> 'ids')) y) q
    LEFT JOIN public.naob_expression_glosses g ON g.id::text = q.id;
  ELSIF p_kind = 'synonym_hints' THEN
    SELECT coalesce(jsonb_agg(x ORDER BY o), '[]'::jsonb) INTO r FROM (
      SELECT jsonb_build_object('source_entity_id', s.source_entity_id, 'naob_gloss', s.naob_gloss,
        'stage1_status', s.stage1_status, 'gloss_id', s.gloss_id) AS x,
        row_number() OVER (ORDER BY s.source_entity_id, s.gloss_id, s.naob_gloss, s.stage1_status) AS o
      FROM public.synonym_candidate_queue s
      WHERE s.target_kind = 'expression' AND s.source_entity_type = 'lexeme' AND s.stage1_status <> 'rejected'
        AND s.target_text ILIKE regexp_replace(p_args ->> 'lemma', '([\\%_])', '\\\1', 'g')
      ORDER BY s.source_entity_id, s.gloss_id, s.naob_gloss, s.stage1_status LIMIT 10) z;
  ELSIF p_kind = 'lexeme_rows' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'lemma', l.lemma, 'pos', l.pos) ORDER BY l.id), '[]'::jsonb) INTO r
    FROM public.lexemes l WHERE l.id::text = ANY (private.d10_basis_text_array_v1(p_args -> 'ids'));
  ELSIF p_kind = 'ordbokene_cache' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('payload', c.payload, 'fetched_at', c.fetched_at)), '[]'::jsonb) INTO r
    FROM public.ordbokene_article_cache c
    WHERE c.article_id = (p_args ->> 'article_id')::bigint AND c.dictionary_code = p_args ->> 'dictionary_code';
  ELSIF p_kind = 'ordbokene_candidates' THEN
    SELECT coalesce(jsonb_agg(x ORDER BY o), '[]'::jsonb) INTO r FROM (
      SELECT jsonb_build_object('id', c.id, 'lemma', c.lemma, 'candidate_article_id', c.candidate_article_id,
        'candidate_dictionary_code', c.candidate_dictionary_code, 'parent_article_id', c.parent_article_id,
        'definition_preview', c.definition_preview, 'examples', c.examples, 'updated_at', c.updated_at) AS x,
        row_number() OVER (ORDER BY c.id) AS o
      FROM public.ordbokene_expression_candidates c
      WHERE c.promoted_expression_id = (p_args ->> 'expression_id')::uuid
        AND c.candidate_article_id = (p_args ->> 'article_id')::bigint
        AND c.candidate_dictionary_code ILIKE 'bm' AND c.parent_dictionary_code ILIKE 'bm'
        AND c.candidate_kind = 'expression' AND c.status IN ('promoted', 'duplicate')
      ORDER BY c.id LIMIT 100) z;
  ELSIF p_kind = 'card_content' THEN
    v_expr := (p_args ->> 'expression_id')::uuid;
    SELECT jsonb_build_array(jsonb_build_object(
      'translations', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'language_code', t.language_code,
         'translation', t.translation, 'translation_type', t.translation_type, 'translation_rank', t.translation_rank,
         'source', t.source) ORDER BY t.id), '[]'::jsonb) FROM public.entity_translations t WHERE t.expression_id = v_expr),
      'examples', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'language_code', x.language_code,
         'example_text', x.example_text, 'translation_uk', x.translation_uk, 'source', x.source) ORDER BY x.id), '[]'::jsonb)
         FROM public.entity_examples x WHERE x.expression_id = v_expr))) INTO r;
  ELSE
    RAISE EXCEPTION 'AI_BASIS_READ_KIND_UNKNOWN: %', p_kind;
  END IF;
  RETURN r;
END $fn$;

REVOKE ALL ON FUNCTION private.d10_basis_rows_v1(text, jsonb) FROM PUBLIC, anon, authenticated;
