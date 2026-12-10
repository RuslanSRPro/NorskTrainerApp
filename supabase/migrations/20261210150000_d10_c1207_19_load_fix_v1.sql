-- C-1207-19 load fix (10.12.2026, analysis of 1122 / 1123 during the 300-item job):
--  1. card_ai_content (stage B) put the keys of both card kinds into one WHERE through CASE: in the cached (generic) plan
--     of the function the index was not usable, every read and every recheck was a full scan of entity_translations
--     and entity_examples (proved on PostgreSQL 16 with plan_cache_mode = force_generic_plan). Now one query per kind.
--  2. naob_expression_glosses had no index by address or by lemma: the reads of stage A (naob_glosses by
--     lower(btrim(expression_lemma)) / naob_slug), the keys of the publication trigger (naob_slug) and other gloss readers
--     scanned the whole table (1123: 7 978 full scans). Two indexes.
-- Not here (not proven by the measurements yet, decided 10.12): queue index rebuild, autovacuum thresholds of the job
-- journal, pg_cron logging, the NAOB page SHA column (a separate package).

CREATE OR REPLACE FUNCTION private.d10_basis_rows_v1(p_kind text, p_args jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE r jsonb; v_expr uuid; v_lex uuid; v_n integer;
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
  -- ---------------------------------------------------------------- C-1207-19 stage B: the reads of a word basis
  ELSIF p_kind = 'word_row' THEN
    -- the card row as the word loader uses it: lemma, part of speech, homograph key, status, notes and the source
    -- evidence (Ordbøkene / NAOB / Lexin / Wiktionary previews); the row is locked by the guarded writes
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'lemma', l.lemma, 'pos', l.pos, 'homograph_key', l.homograph_key,
      'dictionary_status', l.dictionary_status, 'notes', l.notes, 'verification_evidence', l.verification_evidence)), '[]'::jsonb) INTO r
    FROM public.lexemes l WHERE l.id = (p_args ->> 'id')::uuid;
  ELSIF p_kind = 'word_siblings' THEN
    -- the other cards of the same lemma and part of speech (any status: the loaders filter) with their rank-1 primary
    -- translations (any source): the homograph constraint, the sibling checks and the Lexin own-entry rule
    SELECT coalesce(jsonb_agg(x ORDER BY o), '[]'::jsonb) INTO r FROM (
      SELECT jsonb_build_object('id', l.id, 'homograph_key', l.homograph_key, 'dictionary_status', l.dictionary_status,
        'translations', (SELECT coalesce(jsonb_agg(jsonb_build_object('language_code', t.language_code, 'translation', t.translation)
            ORDER BY t.language_code, t.translation, t.id), '[]'::jsonb)
          FROM public.entity_translations t WHERE t.lexeme_id = l.id AND t.expression_id IS NULL
            AND t.translation_type = 'primary' AND t.translation_rank = 1 AND t.language_code IN ('uk', 'en'))) AS x,
        row_number() OVER (ORDER BY l.id) AS o
      FROM public.lexemes l
      WHERE l.lemma = p_args ->> 'lemma' AND l.pos = coalesce(p_args ->> 'pos', '') AND l.id <> (p_args ->> 'id')::uuid) z;
  ELSIF p_kind = 'card_ai_content' THEN
    -- the AI content of a card (word: lexeme_id; expression: expression_id) the review sees: the AI translations with
    -- their evidence (sense addresses, the earlier main sense) and the AI examples with their reviewed highlights.
    -- Not in the fingerprint: updated_at and the other evidence of an example (marks written by the same call).
    -- C-1207-19 fix (10.12): one query per card kind - the CASE of both keys in one WHERE kept the index out of the
    -- cached (generic) plan, every read was a full scan of entity_translations / entity_examples
    IF p_args ? 'expression_id' THEN
      v_expr := (p_args ->> 'expression_id')::uuid;
      SELECT jsonb_build_array(jsonb_build_object(
        'translations', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'language_code', t.language_code,
           'translation', t.translation, 'translation_type', t.translation_type, 'translation_rank', t.translation_rank,
           'enrichment_evidence', t.enrichment_evidence) ORDER BY t.id), '[]'::jsonb)
           FROM public.entity_translations t WHERE t.expression_id = v_expr AND lower(coalesce(t.source, '')) = 'ai_fallback'),
        'examples', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'language_code', x.language_code,
           'example_text', x.example_text, 'translation_uk', x.translation_uk,
           'example_highlights', x.enrichment_evidence -> 'example_highlights') ORDER BY x.id), '[]'::jsonb)
           FROM public.entity_examples x WHERE x.expression_id = v_expr AND lower(coalesce(x.source, '')) = 'ai_fallback'))) INTO r;
    ELSE
      v_lex := (p_args ->> 'lexeme_id')::uuid;
      SELECT jsonb_build_array(jsonb_build_object(
        'translations', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'language_code', t.language_code,
           'translation', t.translation, 'translation_type', t.translation_type, 'translation_rank', t.translation_rank,
           'enrichment_evidence', t.enrichment_evidence) ORDER BY t.id), '[]'::jsonb)
           FROM public.entity_translations t WHERE t.lexeme_id = v_lex AND t.expression_id IS NULL AND lower(coalesce(t.source, '')) = 'ai_fallback'),
        'examples', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'language_code', x.language_code,
           'example_text', x.example_text, 'translation_uk', x.translation_uk,
           'example_highlights', x.enrichment_evidence -> 'example_highlights') ORDER BY x.id), '[]'::jsonb)
           FROM public.entity_examples x WHERE x.lexeme_id = v_lex AND x.expression_id IS NULL AND lower(coalesce(x.source, '')) = 'ai_fallback'))) INTO r;
    END IF;
  ELSIF p_kind = 'word_card' THEN
    -- every translation and example of a word card (any source): what the card has (Lexin rows, own Lexin entries)
    SELECT jsonb_build_array(jsonb_build_object(
      'translations', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'language_code', t.language_code,
         'translation', t.translation, 'translation_type', t.translation_type, 'translation_rank', t.translation_rank,
         'source', t.source, 'source_entry_id', t.source_entry_id) ORDER BY t.id), '[]'::jsonb)
         FROM public.entity_translations t WHERE t.lexeme_id = (p_args ->> 'lexeme_id')::uuid AND t.expression_id IS NULL),
      'examples', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'language_code', x.language_code,
         'example_text', x.example_text, 'translation_uk', x.translation_uk, 'source', x.source) ORDER BY x.id), '[]'::jsonb)
         FROM public.entity_examples x WHERE x.lexeme_id = (p_args ->> 'lexeme_id')::uuid AND x.expression_id IS NULL))) INTO r;
  ELSIF p_kind = 'card_translation_basis' THEN
    -- the translation the card shows (d10_card_translation_basis_v1, the same rule as the shown example)
    SELECT coalesce(jsonb_agg(to_jsonb(b) ORDER BY b.language_code, b.translation_id), '[]'::jsonb) INTO r
    FROM public.d10_card_translation_basis_v1(ARRAY[(p_args ->> 'lexeme_id')::uuid]) b;
  ELSIF p_kind = 'naob_binding' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(b)), '[]'::jsonb) INTO r FROM public.d10_naob_card_binding_v1((p_args ->> 'lexeme_id')::uuid) b;
  ELSIF p_kind = 'morph_bindings' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('lexeme_id', b.lexeme_id, 'dictionary_code', b.dictionary_code,
      'article_id', b.article_id, 'pos', b.pos) ORDER BY b.article_id, b.dictionary_code), '[]'::jsonb) INTO r
    FROM private.authoritative_morphology_article_bindings_v2 b WHERE b.lexeme_id = (p_args ->> 'lexeme_id')::uuid AND b.is_active;
  ELSIF p_kind = 'word_forms' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('form_key', f.form_key, 'primary_values', f.primary_values,
      'alternative_values', f.alternative_values, 'accepted_articles', f.accepted_articles)
      ORDER BY f.form_key, f.primary_values::text, f.alternative_values::text), '[]'::jsonb) INTO r
    FROM public.lexeme_form_display_v2 f WHERE f.lexeme_id = (p_args ->> 'lexeme_id')::uuid AND f.dictionary_code = 'bm';
  ELSIF p_kind = 'component_forms' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.root_lexeme_id, c.form_key, c.article_id), '[]'::jsonb) INTO r
    FROM public.d10_expression_component_forms_v1(ARRAY[(p_args ->> 'expression_id')::uuid]) c;
  -- the snapshots of source pages (Ordbøkene article, NAOB page / search, Lexin answer): identity + content SHA only;
  -- the content and its fetch time come with the same read as meta (d10_basis_meta_v1), outside the fingerprint, so the
  -- same content fetched again later is the same basis (lesson of lys_3) and a changed content is another basis
  ELSIF p_kind = 'ordbokene_article' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('article_id', c.article_id, 'dictionary_code', c.dictionary_code,
      'content_sha256', encode(sha256(convert_to(c.payload::text, 'UTF8')), 'hex'))), '[]'::jsonb) INTO r
    FROM public.ordbokene_article_cache c
    WHERE c.article_id = (p_args ->> 'article_id')::bigint AND c.dictionary_code = p_args ->> 'dictionary_code';
  ELSIF p_kind = 'naob_page' THEN
    -- by the article key (normalized_key = the slug in lower case, as every NAOB page writer keeps it)
    SELECT coalesce(jsonb_agg(jsonb_build_object('slug', c.normalized_key, 'content_sha256', encode(sha256(convert_to(c.html, 'UTF8')), 'hex'))), '[]'::jsonb) INTO r
    FROM public.naob_article_cache c WHERE c.normalized_key = lower(btrim(p_args ->> 'slug')) AND c.html IS NOT NULL;
  ELSIF p_kind = 'naob_search' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('query_key', s.query_key, 'content_sha256', encode(sha256(convert_to(s.html, 'UTF8')), 'hex'))), '[]'::jsonb) INTO r
    FROM private.d10_naob_search_cache_v1 s WHERE s.query_key = lower(btrim(p_args ->> 'query'));
  ELSIF p_kind = 'lexin_response' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('query_key', c.query_key, 'lang', c.lang,
      'content_sha256', encode(sha256(convert_to(c.response::text, 'UTF8')), 'hex'))), '[]'::jsonb) INTO r
    FROM private.d10_lexin_response_cache_v1 c
    WHERE c.query_key = lower(btrim(p_args ->> 'query')) AND c.lang = btrim(p_args ->> 'lang')
      AND c.include_eng = coalesce((p_args ->> 'include_eng')::boolean, false);
  ELSE
    RAISE EXCEPTION 'AI_BASIS_READ_KIND_UNKNOWN: %', p_kind;
  END IF;
  RETURN r;
END $fn$;

REVOKE ALL ON FUNCTION private.d10_basis_rows_v1(text, jsonb) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.d10_basis_meta_v1(p_kind text, p_args jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE m jsonb;
BEGIN
  IF p_kind = 'ordbokene_article' THEN
    SELECT jsonb_build_object('payload', c.payload, 'fetched_at', c.fetched_at) INTO m FROM public.ordbokene_article_cache c
    WHERE c.article_id = (p_args ->> 'article_id')::bigint AND c.dictionary_code = p_args ->> 'dictionary_code';
  ELSIF p_kind = 'naob_page' THEN
    SELECT jsonb_build_object('html', c.html, 'url', c.url, 'fetched_at', c.fetched_at) INTO m FROM public.naob_article_cache c
    WHERE c.normalized_key = lower(btrim(p_args ->> 'slug')) AND c.html IS NOT NULL;
  ELSIF p_kind = 'naob_search' THEN
    SELECT jsonb_build_object('html', s.html, 'url', s.url, 'fetched_at', s.fetched_at) INTO m
    FROM private.d10_naob_search_cache_v1 s WHERE s.query_key = lower(btrim(p_args ->> 'query'));
  ELSIF p_kind = 'lexin_response' THEN
    SELECT jsonb_build_object('response', c.response, 'fetched_at', c.fetched_at) INTO m FROM private.d10_lexin_response_cache_v1 c
    WHERE c.query_key = lower(btrim(p_args ->> 'query')) AND c.lang = btrim(p_args ->> 'lang')
      AND c.include_eng = coalesce((p_args ->> 'include_eng')::boolean, false);
  ELSIF p_kind = 'word_row' THEN
    -- the review mark of the card at the read (not a basis: the guarded write clears exactly this mark, never a later one)
    SELECT jsonb_build_object('review_mark', (SELECT jsonb_build_object('reason', rr.reason, 'recorded_at', rr.recorded_at)
      FROM private.d10_ai_review_rejections_v1 rr WHERE rr.lexeme_id = (p_args ->> 'id')::uuid)) INTO m;
  ELSIF p_kind = 'card_ai_content' AND p_args ? 'expression_id' THEN
    -- versions of the AI rows (the old-example mark checks its own row version); one query per card kind (index)
    SELECT jsonb_build_object(
      'translations', (SELECT coalesce(jsonb_object_agg(t.id::text, t.updated_at), '{}'::jsonb) FROM public.entity_translations t
        WHERE t.expression_id = (p_args ->> 'expression_id')::uuid AND lower(coalesce(t.source, '')) = 'ai_fallback'),
      'examples', (SELECT coalesce(jsonb_object_agg(x.id::text, jsonb_build_object('updated_at', x.updated_at, 'enrichment_evidence', x.enrichment_evidence)), '{}'::jsonb)
        FROM public.entity_examples x WHERE x.expression_id = (p_args ->> 'expression_id')::uuid AND lower(coalesce(x.source, '')) = 'ai_fallback')) INTO m;
  ELSIF p_kind = 'card_ai_content' THEN
    SELECT jsonb_build_object(
      'translations', (SELECT coalesce(jsonb_object_agg(t.id::text, t.updated_at), '{}'::jsonb) FROM public.entity_translations t
        WHERE t.lexeme_id = (p_args ->> 'lexeme_id')::uuid AND t.expression_id IS NULL AND lower(coalesce(t.source, '')) = 'ai_fallback'),
      'examples', (SELECT coalesce(jsonb_object_agg(x.id::text, jsonb_build_object('updated_at', x.updated_at, 'enrichment_evidence', x.enrichment_evidence)), '{}'::jsonb)
        FROM public.entity_examples x WHERE x.lexeme_id = (p_args ->> 'lexeme_id')::uuid AND x.expression_id IS NULL AND lower(coalesce(x.source, '')) = 'ai_fallback')) INTO m;
  END IF;
  RETURN m;
END $fn$;

REVOKE ALL ON FUNCTION private.d10_basis_meta_v1(text, jsonb) FROM PUBLIC, anon, authenticated;

CREATE INDEX IF NOT EXISTS naob_expression_glosses_slug_idx_v1 ON public.naob_expression_glosses (naob_slug);
CREATE INDEX IF NOT EXISTS naob_expression_glosses_lemma_idx_v1 ON public.naob_expression_glosses (lower(btrim(expression_lemma)));
