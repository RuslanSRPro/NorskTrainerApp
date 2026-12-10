-- C-1207-19 stage B (decided 10.12.2026): the publication of a WORD checks, inside its own transaction, that the basis
-- the review saw is still the current one, and every change of a card made on the strength of a review (retirement of
-- refused AI content, the mark of a refused old example) checks the basis AND the exact content the review concerned.
--  * new reads of d10_basis_read_v1 for the word basis: word_row (incl. verification_evidence and notes), word_siblings
--    (homograph cards with their translations), card_ai_content (AI rows the review sees; words and expressions),
--    word_card, card_translation_basis, naob_binding, morph_bindings, word_forms, component_forms;
--  * source pages read through the database (decided: Ordbøkene via its cache, variant a): ordbokene_article, naob_page,
--    naob_search, lexin_response - identity + content SHA in the fingerprint, the content and its fetch time as meta
--    (the same content fetched again is the same basis; a changed content is another basis);
--  * writers of these sets take the keys shared (triggers); the guarded writes take them exclusive (lock_timeout 200 ms:
--    AI_BASIS_BUSY), lock the card row and recheck every read (AI_BASIS_CHANGED);
--  * d10_publish_word_guarded_v1: translations, example (replace / remove_stale) and notes in ONE transaction with explicit
--    actions only; the review mark read with the basis is cleared in the same transaction (a later mark stays);
--  * d10_retire_refused_ai_content_guarded_v1, d10_mark_old_word_example_rejected_guarded_v1;
--  * every guarded write (also the expression one of stage A) returns the fingerprints of the card reads after its own
--    write (refreshed), so a later write of the same call compares with its own result.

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
    v_expr := (p_args ->> 'expression_id')::uuid;
    SELECT jsonb_build_array(jsonb_build_object(
      'translations', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'language_code', t.language_code,
         'translation', t.translation, 'translation_type', t.translation_type, 'translation_rank', t.translation_rank,
         'enrichment_evidence', t.enrichment_evidence) ORDER BY t.id), '[]'::jsonb)
         FROM public.entity_translations t WHERE lower(coalesce(t.source, '')) = 'ai_fallback'
           AND (CASE WHEN v_expr IS NOT NULL THEN t.expression_id = v_expr
                     ELSE t.lexeme_id = (p_args ->> 'lexeme_id')::uuid AND t.expression_id IS NULL END)),
      'examples', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'language_code', x.language_code,
         'example_text', x.example_text, 'translation_uk', x.translation_uk,
         'example_highlights', x.enrichment_evidence -> 'example_highlights') ORDER BY x.id), '[]'::jsonb)
         FROM public.entity_examples x WHERE lower(coalesce(x.source, '')) = 'ai_fallback'
           AND (CASE WHEN v_expr IS NOT NULL THEN x.expression_id = v_expr
                     ELSE x.lexeme_id = (p_args ->> 'lexeme_id')::uuid AND x.expression_id IS NULL END)))) INTO r;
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

-- ---------------------------------------------------------------- the content of a snapshot read (outside the fingerprint)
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
  ELSIF p_kind = 'card_ai_content' THEN
    -- versions of the AI rows (the old-example mark checks its own row version)
    SELECT jsonb_build_object(
      'translations', (SELECT coalesce(jsonb_object_agg(t.id::text, t.updated_at), '{}'::jsonb) FROM public.entity_translations t
        WHERE lower(coalesce(t.source, '')) = 'ai_fallback' AND (CASE WHEN p_args ? 'expression_id'
          THEN t.expression_id = (p_args ->> 'expression_id')::uuid ELSE t.lexeme_id = (p_args ->> 'lexeme_id')::uuid AND t.expression_id IS NULL END)),
      'examples', (SELECT coalesce(jsonb_object_agg(x.id::text, jsonb_build_object('updated_at', x.updated_at, 'enrichment_evidence', x.enrichment_evidence)), '{}'::jsonb)
        FROM public.entity_examples x WHERE lower(coalesce(x.source, '')) = 'ai_fallback' AND (CASE WHEN p_args ? 'expression_id'
          THEN x.expression_id = (p_args ->> 'expression_id')::uuid ELSE x.lexeme_id = (p_args ->> 'lexeme_id')::uuid AND x.expression_id IS NULL END))) INTO m;
  END IF;
  RETURN m;
END $fn$;

-- every read returns its rows, their fingerprint and (for a snapshot read) its content, from one snapshot
CREATE OR REPLACE FUNCTION public.d10_basis_read_v1(p_kind text, p_args jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v jsonb;
BEGIN
  v := private.d10_basis_rows_v1(p_kind, p_args);
  RETURN jsonb_build_object('kind', p_kind, 'args', p_args, 'rows', v, 'fp', md5(v::text),
    'meta', private.d10_basis_meta_v1(p_kind, p_args));
END $fn$;

-- ---------------------------------------------------------------- the NAOB search page snapshot (search listing)
CREATE TABLE IF NOT EXISTS private.d10_naob_search_cache_v1 (
  query_key text PRIMARY KEY,
  url text NOT NULL,
  html text NOT NULL,
  fetched_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.d10_naob_search_cache_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_naob_search_cache_v1 FROM PUBLIC;
CREATE OR REPLACE FUNCTION public.d10_naob_search_cache_put_v1(p_query text, p_url text, p_html text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'private' AS $fn$
BEGIN
  IF nullif(btrim(p_query), '') IS NULL OR nullif(btrim(p_url), '') IS NULL OR p_html IS NULL THEN
    RAISE EXCEPTION 'NAOB_SEARCH_CACHE_ARGS_REQUIRED';
  END IF;
  INSERT INTO private.d10_naob_search_cache_v1 (query_key, url, html, fetched_at)
  VALUES (lower(btrim(p_query)), p_url, p_html, now())
  ON CONFLICT (query_key) DO UPDATE SET url = excluded.url, html = excluded.html, fetched_at = now();
  DELETE FROM private.d10_naob_search_cache_v1 WHERE fetched_at < now() - interval '30 days';
END $fn$;
REVOKE ALL ON FUNCTION public.d10_naob_search_cache_put_v1(text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_search_cache_put_v1(text, text, text) TO service_role;

-- ---------------------------------------------------------------- writers of the word basis take the keys (shared)
-- families: lx (cards of one lemma + part of speech), wl (sources bound to one card: article bindings, NAOB card
-- binding, forms, card status), xr (expression roots), np (NAOB page by key), ns (NAOB search), lr (Lexin answer),
-- cc (content of a card, also the pinned main sense and the catalog entries of a card)
CREATE OR REPLACE FUNCTION private.d10_basis_trg_lexemes_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    PERFORM private.d10_basis_writer_lock_v1('lx', ARRAY[NEW.lemma || '|' || coalesce(NEW.pos, '')]);
    PERFORM private.d10_basis_writer_lock_v1('wl', ARRAY[NEW.id::text]);
  END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM private.d10_basis_writer_lock_v1('lx', ARRAY[OLD.lemma || '|' || coalesce(OLD.pos, '')]);
    PERFORM private.d10_basis_writer_lock_v1('wl', ARRAY[OLD.id::text]);
  END IF;
  RETURN NULL;
END $fn$;

CREATE OR REPLACE FUNCTION private.d10_basis_trg_card_sources_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE col text := TG_ARGV[0]; fam text := TG_ARGV[1];
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    EXECUTE format('SELECT private.d10_basis_writer_lock_v1(%L, ARRAY(SELECT (r.%I)::text FROM new_rows r))', fam, col); END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    EXECUTE format('SELECT private.d10_basis_writer_lock_v1(%L, ARRAY(SELECT (r.%I)::text FROM old_rows r))', fam, col); END IF;
  RETURN NULL;
END $fn$;

CREATE OR REPLACE FUNCTION private.d10_basis_trg_main_sense_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    PERFORM private.d10_basis_writer_lock_v1('cc', ARRAY(SELECT 'e:' || r.expression_id FROM new_rows r WHERE r.expression_id IS NOT NULL
      UNION ALL SELECT 'l:' || r.lexeme_id FROM new_rows r WHERE r.lexeme_id IS NOT NULL)); END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM private.d10_basis_writer_lock_v1('cc', ARRAY(SELECT 'e:' || r.expression_id FROM old_rows r WHERE r.expression_id IS NOT NULL
      UNION ALL SELECT 'l:' || r.lexeme_id FROM old_rows r WHERE r.lexeme_id IS NOT NULL)); END IF;
  RETURN NULL;
END $fn$;

-- a catalog entry moved to / away from a card changes the translation the card shows (card_translation_basis)
CREATE OR REPLACE FUNCTION private.d10_basis_trg_catalog_card_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') AND NEW.lexeme_id IS NOT NULL THEN
    PERFORM private.d10_basis_writer_lock_v1('cc', ARRAY['l:' || NEW.lexeme_id]); END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') AND OLD.lexeme_id IS NOT NULL THEN
    PERFORM private.d10_basis_writer_lock_v1('cc', ARRAY['l:' || OLD.lexeme_id]); END IF;
  RETURN NULL;
END $fn$;

CREATE OR REPLACE FUNCTION private.d10_basis_trg_lexin_cache_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    PERFORM private.d10_basis_writer_lock_v1('lr', ARRAY(SELECT r.query_key || '|' || r.lang || '|' || r.include_eng FROM new_rows r)); END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM private.d10_basis_writer_lock_v1('lr', ARRAY(SELECT r.query_key || '|' || r.lang || '|' || r.include_eng FROM old_rows r)); END IF;
  RETURN NULL;
END $fn$;

DROP TRIGGER IF EXISTS zz_d10_basis_lexemes_v1 ON public.lexemes;
CREATE TRIGGER zz_d10_basis_lexemes_v1 AFTER INSERT OR DELETE OR UPDATE OF lemma, pos, homograph_key, dictionary_status
  ON public.lexemes FOR EACH ROW EXECUTE FUNCTION private.d10_basis_trg_lexemes_v1();
DROP TRIGGER IF EXISTS zz_d10_basis_catalog_card_v1 ON public.expression_catalog;
CREATE TRIGGER zz_d10_basis_catalog_card_v1 AFTER INSERT OR DELETE OR UPDATE OF lexeme_id
  ON public.expression_catalog FOR EACH ROW EXECUTE FUNCTION private.d10_basis_trg_catalog_card_v1();
DO $do$
DECLARE t record;
BEGIN
  FOR t IN SELECT * FROM (VALUES
    ('private.authoritative_morphology_article_bindings_v2', 'private.d10_basis_trg_card_sources_v1', 'lexeme_id', 'wl'),
    ('private.d10_naob_homograph_cards_v1', 'private.d10_basis_trg_card_sources_v1', 'card_lexeme_id', 'wl'),
    ('public.lexeme_form_display_v2', 'private.d10_basis_trg_card_sources_v1', 'lexeme_id', 'wl'),
    ('private.lexeme360_expression_roots_v1', 'private.d10_basis_trg_card_sources_v1', 'expression_id', 'xr'),
    ('public.naob_article_cache', 'private.d10_basis_trg_card_sources_v1', 'normalized_key', 'np'),
    ('private.d10_naob_search_cache_v1', 'private.d10_basis_trg_card_sources_v1', 'query_key', 'ns'),
    ('private.d10_card_main_sense_v1', 'private.d10_basis_trg_main_sense_v1', NULL, NULL),
    ('private.d10_lexin_response_cache_v1', 'private.d10_basis_trg_lexin_cache_v1', NULL, NULL)) AS x(tbl, fn, col, fam)
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS zz_d10_basis_ins_v1 ON %s', t.tbl);
    EXECUTE format('DROP TRIGGER IF EXISTS zz_d10_basis_upd_v1 ON %s', t.tbl);
    EXECUTE format('DROP TRIGGER IF EXISTS zz_d10_basis_del_v1 ON %s', t.tbl);
    EXECUTE format('CREATE TRIGGER zz_d10_basis_ins_v1 AFTER INSERT ON %s REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION %s(%s)',
      t.tbl, t.fn, CASE WHEN t.col IS NULL THEN '' ELSE quote_literal(t.col) || ', ' || quote_literal(t.fam) END);
    EXECUTE format('CREATE TRIGGER zz_d10_basis_upd_v1 AFTER UPDATE ON %s REFERENCING OLD TABLE AS old_rows NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION %s(%s)',
      t.tbl, t.fn, CASE WHEN t.col IS NULL THEN '' ELSE quote_literal(t.col) || ', ' || quote_literal(t.fam) END);
    EXECUTE format('CREATE TRIGGER zz_d10_basis_del_v1 AFTER DELETE ON %s REFERENCING OLD TABLE AS old_rows FOR EACH STATEMENT EXECUTE FUNCTION %s(%s)',
      t.tbl, t.fn, CASE WHEN t.col IS NULL THEN '' ELSE quote_literal(t.col) || ', ' || quote_literal(t.fam) END);
  END LOOP;
END $do$;

-- ---------------------------------------------------------------- the keys of a manifest (stage A keys + the word basis)
CREATE OR REPLACE FUNCTION private.d10_basis_manifest_keys_v1(p_manifest jsonb)
RETURNS bigint[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  WITH e AS (SELECT x ->> 'kind' AS kind, x -> 'args' AS a FROM jsonb_array_elements(p_manifest) x),
  k(family, value) AS (
    SELECT 'sc', a ->> 'expression_id' FROM e WHERE kind = 'latest_check'
    UNION SELECT 'gl_lemma', lower(btrim(y)) FROM e, unnest(private.d10_basis_text_array_v1(a -> 'lemmas')) y WHERE kind = 'naob_glosses'
    UNION SELECT 'gl_slug', y FROM e, unnest(private.d10_basis_text_array_v1(a -> 'slugs')) y WHERE kind = 'naob_glosses'
    UNION SELECT 'gl_slug', g.naob_slug FROM e, unnest(private.d10_basis_text_array_v1(a -> 'ids')) y
          JOIN public.naob_expression_glosses g ON g.id::text = y WHERE kind = 'naob_gloss_ids'
    UNION SELECT 'syn', lower(a ->> 'lemma') FROM e WHERE kind = 'synonym_hints'
    UNION SELECT 'oc', a ->> 'article_id' FROM e WHERE kind = 'ordbokene_candidates'
    UNION SELECT 'cc', 'e:' || (a ->> 'expression_id') FROM e WHERE kind = 'card_content'
    UNION SELECT 'ac', (a ->> 'dictionary_code') || ':' || (a ->> 'article_id') FROM e WHERE kind IN ('ordbokene_cache', 'ordbokene_article')
    -- C-1207-19 stage B
    UNION SELECT 'lx', (a ->> 'lemma') || '|' || coalesce(a ->> 'pos', '') FROM e WHERE kind = 'word_siblings'
    UNION SELECT 'cc', 'l:' || l.id FROM e JOIN public.lexemes l ON l.lemma = e.a ->> 'lemma' AND l.pos = coalesce(e.a ->> 'pos', '')
          WHERE kind = 'word_siblings'
    UNION SELECT 'cc', CASE WHEN a ? 'expression_id' THEN 'e:' || (a ->> 'expression_id') ELSE 'l:' || (a ->> 'lexeme_id') END
          FROM e WHERE kind = 'card_ai_content'
    UNION SELECT 'cc', 'l:' || (a ->> 'lexeme_id') FROM e WHERE kind IN ('word_card', 'card_translation_basis')
    UNION SELECT 'cc', 'e:' || x.id FROM e JOIN public.expression_catalog x ON x.lexeme_id = (e.a ->> 'lexeme_id')::uuid
          WHERE kind = 'card_translation_basis'
    UNION SELECT 'wl', a ->> 'lexeme_id' FROM e WHERE kind IN ('naob_binding', 'morph_bindings', 'word_forms')
    UNION SELECT 'xr', a ->> 'expression_id' FROM e WHERE kind = 'component_forms'
    UNION SELECT 'wl', r.root_lexeme_id::text FROM e JOIN private.lexeme360_expression_roots_v1 r
          ON r.expression_id = (e.a ->> 'expression_id')::uuid WHERE kind = 'component_forms'
    UNION SELECT 'np', lower(btrim(a ->> 'slug')) FROM e WHERE kind = 'naob_page'
    UNION SELECT 'ns', lower(btrim(a ->> 'query')) FROM e WHERE kind = 'naob_search'
    UNION SELECT 'lr', lower(btrim(a ->> 'query')) || '|' || btrim(a ->> 'lang') || '|' || coalesce((a ->> 'include_eng')::boolean, false)
          FROM e WHERE kind = 'lexin_response'),
  fam AS (SELECT DISTINCT family FROM k UNION
          SELECT 'gl_lemma' FROM e WHERE kind IN ('naob_glosses') UNION SELECT 'gl_slug' FROM e WHERE kind IN ('naob_glosses', 'naob_gloss_ids')
          UNION SELECT 'cc' FROM e WHERE kind = 'word_siblings' UNION SELECT 'wl' FROM e WHERE kind = 'component_forms')
  SELECT coalesce(array_agg(DISTINCT key ORDER BY key), '{}') FROM (
    SELECT private.d10_basis_key_v1(family, value) AS key FROM k WHERE value IS NOT NULL
    UNION SELECT private.d10_basis_key_v1(family, '*') FROM fam) z;
$fn$;

-- ---------------------------------------------------------------- the guard of a word / card write (stage B)
-- takes the keys of the manifest and the card rows (a running writer: AI_BASIS_BUSY), then rechecks every read of the
-- manifest (AI_BASIS_CHANGED). p_lock_word: the card row read by word_row is locked FOR UPDATE (a write to the card)
-- or FOR SHARE (a write of its content only).
CREATE OR REPLACE FUNCTION private.d10_basis_guard_v1(p_manifest jsonb, p_update_word boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_key bigint; v_entry jsonb; v_old_timeout text;
BEGIN
  IF jsonb_typeof(p_manifest) IS DISTINCT FROM 'array' OR jsonb_array_length(p_manifest) = 0
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_manifest) x WHERE nullif(x ->> 'fp', '') IS NULL OR nullif(x ->> 'kind', '') IS NULL)
    THEN RAISE EXCEPTION 'AI_BASIS_MANIFEST_REQUIRED'; END IF;
  v_old_timeout := current_setting('lock_timeout');
  PERFORM set_config('lock_timeout', '200ms', true);
  BEGIN
    FOREACH v_key IN ARRAY private.d10_basis_manifest_keys_v1(p_manifest) LOOP PERFORM pg_advisory_xact_lock(v_key); END LOOP;
    IF p_update_word THEN
      PERFORM 1 FROM public.lexemes l WHERE l.id::text IN (SELECT x -> 'args' ->> 'id' FROM jsonb_array_elements(p_manifest) x
        WHERE x ->> 'kind' = 'word_row') ORDER BY l.id FOR UPDATE;
    ELSE
      PERFORM 1 FROM public.lexemes l WHERE l.id::text IN (SELECT x -> 'args' ->> 'id' FROM jsonb_array_elements(p_manifest) x
        WHERE x ->> 'kind' = 'word_row') ORDER BY l.id FOR SHARE;
    END IF;
    PERFORM 1 FROM public.expression_catalog c WHERE c.id::text IN (SELECT x -> 'args' ->> 'id' FROM jsonb_array_elements(p_manifest) x
      WHERE x ->> 'kind' = 'expression_row') ORDER BY c.id FOR SHARE;
    PERFORM 1 FROM public.lexemes l WHERE l.id::text IN (SELECT y FROM jsonb_array_elements(p_manifest) x,
      unnest(private.d10_basis_text_array_v1(x -> 'args' -> 'ids')) y WHERE x ->> 'kind' = 'lexeme_rows') ORDER BY l.id FOR SHARE;
  EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
    RAISE EXCEPTION 'AI_BASIS_BUSY: a writer of the basis is running - the write gives way';
  END;
  PERFORM set_config('lock_timeout', v_old_timeout, true);
  FOR v_entry IN SELECT x FROM jsonb_array_elements(p_manifest) x LOOP
    IF md5(private.d10_basis_rows_v1(v_entry ->> 'kind', v_entry -> 'args')::text) IS DISTINCT FROM v_entry ->> 'fp' THEN
      RAISE EXCEPTION 'AI_BASIS_CHANGED: % changed after the review read it', v_entry ->> 'kind';
    END IF;
  END LOOP;
END $fn$;
REVOKE ALL ON FUNCTION private.d10_basis_guard_v1(jsonb, boolean) FROM PUBLIC, anon, authenticated;

-- the fingerprints of the card reads after the call's own write (same transaction: no other write in between), so a
-- later write of the same call compares with its own result, never with the state before it
CREATE OR REPLACE FUNCTION private.d10_basis_refreshed_v1(p_manifest jsonb, p_lexeme_id uuid, p_expression_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind', x ->> 'kind', 'args', x -> 'args',
    'fp', md5(private.d10_basis_rows_v1(x ->> 'kind', x -> 'args')::text)) ORDER BY o), '[]'::jsonb)
  FROM jsonb_array_elements(p_manifest) WITH ORDINALITY AS z(x, o)
  WHERE (x ->> 'kind' IN ('card_ai_content', 'word_card', 'card_translation_basis', 'word_row')
         AND (x -> 'args' ->> 'lexeme_id' = p_lexeme_id::text OR x -> 'args' ->> 'id' = p_lexeme_id::text))
     OR (x ->> 'kind' IN ('card_ai_content', 'card_content') AND x -> 'args' ->> 'expression_id' = p_expression_id::text);
$fn$;
REVOKE ALL ON FUNCTION private.d10_basis_refreshed_v1(jsonb, uuid, uuid) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------- the guarded publication of a word card
-- One transaction: the guard (keys, card row FOR UPDATE, every read rechecked), then ONLY the explicit actions:
--   translations {action:'replace', rows}      - the AI rows of these languages replaced (d10_publish_word_translations_v1)
--   example      {action:'replace', row}       - the AI example replaced (old AI examples removed, the new one inserted)
--                {action:'remove_stale'}       - the earlier AI example removed (only together with new translations)
--   notes        {action:'set', value, expected_old} - written only while the card still has the notes the call read
--   clear_mark   {recorded_at}                 - the review mark recorded at that time removed (a later mark stays)
-- A missing action means "not requested": an empty field of the answer never becomes a removal. Any failure leaves
-- the whole card as it was.
CREATE OR REPLACE FUNCTION public.d10_publish_word_guarded_v1(p_lexeme_id uuid, p_actions jsonb, p_manifest jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_tr jsonb; v_ex jsonb; v_notes jsonb; v_mark jsonb; v_res jsonb; v_n integer;
  v_written integer := 0; v_example boolean := false; v_removed integer := 0; v_notes_written boolean := false; v_cleared boolean := false;
BEGIN
  IF p_lexeme_id IS NULL OR jsonb_typeof(p_actions) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'WORD_ACTIONS_REQUIRED'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_actions) k WHERE k NOT IN ('translations', 'example', 'notes', 'clear_mark')) THEN
    RAISE EXCEPTION 'WORD_ACTION_UNKNOWN';
  END IF;
  v_tr := p_actions -> 'translations'; v_ex := p_actions -> 'example'; v_notes := p_actions -> 'notes'; v_mark := p_actions -> 'clear_mark';
  IF v_tr IS NULL AND v_ex IS NULL AND v_notes IS NULL THEN RAISE EXCEPTION 'WORD_ACTIONS_REQUIRED: nothing to publish'; END IF;
  IF v_tr IS NOT NULL AND (v_tr ->> 'action' IS DISTINCT FROM 'replace' OR jsonb_typeof(v_tr -> 'rows') IS DISTINCT FROM 'array') THEN
    RAISE EXCEPTION 'WORD_ACTION_INVALID: translations'; END IF;
  IF v_ex IS NOT NULL AND v_ex ->> 'action' NOT IN ('replace', 'remove_stale') THEN RAISE EXCEPTION 'WORD_ACTION_INVALID: example'; END IF;
  IF v_ex ->> 'action' = 'remove_stale' AND v_tr IS NULL THEN
    RAISE EXCEPTION 'WORD_ACTION_INVALID: an earlier example is removed only together with new translations';
  END IF;
  IF v_ex ->> 'action' = 'replace' AND (jsonb_typeof(v_ex -> 'row') IS DISTINCT FROM 'object'
      OR (v_ex -> 'row' ->> 'lexeme_id') IS DISTINCT FROM p_lexeme_id::text OR (v_ex -> 'row' ->> 'expression_id') IS NOT NULL
      OR (v_ex -> 'row' ->> 'source') IS DISTINCT FROM 'ai_fallback' OR (v_ex -> 'row' ->> 'language_code') IS DISTINCT FROM 'nb'
      OR nullif(btrim(v_ex -> 'row' ->> 'example_text'), '') IS NULL
      OR (v_ex -> 'row' #>> '{enrichment_evidence,review,status}') IS DISTINCT FROM 'accepted') THEN
    RAISE EXCEPTION 'WORD_EXAMPLE_ROW_INVALID';
  END IF;
  IF v_notes IS NOT NULL AND (v_notes ->> 'action' IS DISTINCT FROM 'set' OR nullif(btrim(v_notes ->> 'value'), '') IS NULL
      OR NOT (v_notes ? 'expected_old')) THEN RAISE EXCEPTION 'WORD_ACTION_INVALID: notes'; END IF;
  IF jsonb_typeof(p_manifest) IS DISTINCT FROM 'array' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_manifest) x
      WHERE x ->> 'kind' = 'word_row' AND x -> 'args' ->> 'id' = p_lexeme_id::text) THEN
    RAISE EXCEPTION 'AI_BASIS_MANIFEST_REQUIRED';
  END IF;

  PERFORM private.d10_basis_guard_v1(p_manifest, true);

  IF v_tr IS NOT NULL THEN
    v_res := public.d10_publish_word_translations_v1(p_lexeme_id, v_tr -> 'rows');
    v_written := coalesce((v_res ->> 'written')::integer, 0);
  END IF;
  IF v_ex IS NOT NULL THEN
    DELETE FROM public.entity_examples x WHERE x.lexeme_id = p_lexeme_id AND x.expression_id IS NULL AND x.source = 'ai_fallback';
    GET DIAGNOSTICS v_removed = ROW_COUNT;
    IF v_ex ->> 'action' = 'replace' THEN
      INSERT INTO public.entity_examples (lexeme_id, expression_id, language_code, example_text, translation_uk, source, source_type,
        enrichment_evidence, updated_at)
      VALUES (p_lexeme_id, NULL, 'nb', btrim(v_ex -> 'row' ->> 'example_text'), nullif(btrim(v_ex -> 'row' ->> 'translation_uk'), ''),
        'ai_fallback', coalesce(v_ex -> 'row' ->> 'source_type', 'ai_example'), v_ex -> 'row' -> 'enrichment_evidence', now());
      v_example := true;
    END IF;
  END IF;
  IF v_notes IS NOT NULL THEN
    UPDATE public.lexemes SET notes = btrim(v_notes ->> 'value'), updated_at = now()
     WHERE id = p_lexeme_id AND notes IS NOT DISTINCT FROM (v_notes ->> 'expected_old');
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 0 THEN RAISE EXCEPTION 'AI_BASIS_CHANGED: notes changed after the review read them'; END IF;
    v_notes_written := true;
  END IF;
  IF v_mark IS NOT NULL AND (v_mark ->> 'recorded_at') IS NOT NULL THEN
    DELETE FROM private.d10_ai_review_rejections_v1 WHERE lexeme_id = p_lexeme_id AND recorded_at = (v_mark ->> 'recorded_at')::timestamptz;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_cleared := v_n > 0;
  END IF;
  RETURN jsonb_build_object('ok', true, 'translations_written', v_written, 'example_written', v_example,
    'examples_removed', v_removed, 'notes_written', v_notes_written, 'mark_cleared', v_cleared,
    'refreshed', private.d10_basis_refreshed_v1(p_manifest, p_lexeme_id, NULL));
END $fn$;
REVOKE ALL ON FUNCTION public.d10_publish_word_guarded_v1(uuid, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_publish_word_guarded_v1(uuid, jsonb, jsonb) TO service_role;

-- ---------------------------------------------------------------- guarded retirement of refused AI content
-- The basis AND the exact AI content the refusal concerned (card_ai_content read with the basis) must be unchanged:
-- a late refusal never removes a translation / example corrected since (AI_BASIS_CHANGED, nothing removed).
CREATE OR REPLACE FUNCTION public.d10_retire_refused_ai_content_guarded_v1(p_lexeme_id uuid, p_expression_id uuid, p_job_id uuid,
  p_reason text, p_manifest jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_res jsonb;
BEGIN
  IF jsonb_typeof(p_manifest) IS DISTINCT FROM 'array' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_manifest) x
      WHERE x ->> 'kind' = 'card_ai_content' AND (CASE WHEN p_expression_id IS NOT NULL
        THEN x -> 'args' ->> 'expression_id' = p_expression_id::text ELSE x -> 'args' ->> 'lexeme_id' = p_lexeme_id::text END)) THEN
    RAISE EXCEPTION 'AI_BASIS_MANIFEST_REQUIRED: the AI content the refusal concerned was not read';
  END IF;
  PERFORM private.d10_basis_guard_v1(p_manifest, false);
  v_res := public.d10_retire_refused_ai_content_v2(p_lexeme_id, p_expression_id, p_job_id, p_reason);
  RETURN v_res || jsonb_build_object('refreshed', private.d10_basis_refreshed_v1(p_manifest, p_lexeme_id, p_expression_id));
END $fn$;
REVOKE ALL ON FUNCTION public.d10_retire_refused_ai_content_guarded_v1(uuid, uuid, uuid, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_retire_refused_ai_content_guarded_v1(uuid, uuid, uuid, text, jsonb) TO service_role;

-- ---------------------------------------------------------------- guarded mark of a refused old word example
-- the mark takes the example out of the card's example choice (d10_card_example_candidates_v1): a change of the card,
-- so the basis is rechecked; the row version check of v1 stays (marked = false when the example changed since)
CREATE OR REPLACE FUNCTION public.d10_mark_old_word_example_rejected_guarded_v1(p_id uuid, p_updated_at timestamptz,
  p_lexeme_id uuid, p_reason text, p_manifest jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_n integer;
BEGIN
  IF jsonb_typeof(p_manifest) IS DISTINCT FROM 'array' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_manifest) x
      WHERE x ->> 'kind' = 'card_ai_content' AND x -> 'args' ->> 'lexeme_id' = p_lexeme_id::text) THEN
    RAISE EXCEPTION 'AI_BASIS_MANIFEST_REQUIRED: the AI content of the card was not read';
  END IF;
  PERFORM private.d10_basis_guard_v1(p_manifest, false);
  UPDATE public.entity_examples
     SET enrichment_evidence = coalesce(enrichment_evidence, '{}'::jsonb) ||
         jsonb_build_object('old_example_rejection', jsonb_build_object('reason', p_reason, 'at', now())),
         updated_at = now()
   WHERE id = p_id AND updated_at = p_updated_at AND lexeme_id = p_lexeme_id
     AND expression_id IS NULL AND source = 'ai_fallback';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'marked', v_n > 0, 'refreshed', private.d10_basis_refreshed_v1(p_manifest, p_lexeme_id, NULL));
END $fn$;
REVOKE ALL ON FUNCTION public.d10_mark_old_word_example_rejected_guarded_v1(uuid, timestamptz, uuid, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_mark_old_word_example_rejected_guarded_v1(uuid, timestamptz, uuid, text, jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.d10_publish_expression_guarded_v1(p_expression_id uuid, p_variant text,
  p_translations jsonb, p_example jsonb, p_manifest jsonb, p_continuation jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_key bigint; v_entry jsonb; v_old_timeout text; v_res jsonb;
  c_id uuid; c_status text; c_token uuid; c_until timestamptz; c_sha text; c_kind text; c_entity uuid; v_snap jsonb;
BEGIN
  IF jsonb_typeof(p_manifest) IS DISTINCT FROM 'array' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_manifest) x
      WHERE x ->> 'kind' = 'expression_row' AND x -> 'args' ->> 'id' = p_expression_id::text)
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_manifest) x WHERE nullif(x ->> 'fp', '') IS NULL)
    THEN RAISE EXCEPTION 'AI_BASIS_MANIFEST_REQUIRED'; END IF;
  IF p_variant NOT IN ('v2', 'v3', 'v4', 'v5', 'example_v1') THEN RAISE EXCEPTION 'AI_PUBLISH_VARIANT_UNKNOWN: %', p_variant; END IF;

  -- the keys and the rows of the basis; a publication gives way to a running writer (lock_timeout < deadlock_timeout)
  v_old_timeout := current_setting('lock_timeout');
  PERFORM set_config('lock_timeout', '200ms', true);
  BEGIN
    FOREACH v_key IN ARRAY private.d10_basis_manifest_keys_v1(p_manifest) LOOP PERFORM pg_advisory_xact_lock(v_key); END LOOP;
    PERFORM 1 FROM public.expression_catalog WHERE id = p_expression_id FOR UPDATE;
    PERFORM 1 FROM public.lexemes l WHERE l.id::text IN (SELECT y FROM jsonb_array_elements(p_manifest) x,
      unnest(private.d10_basis_text_array_v1(x -> 'args' -> 'ids')) y WHERE x ->> 'kind' = 'lexeme_rows') FOR SHARE;
    PERFORM 1 FROM public.ordbokene_article_cache oc, jsonb_array_elements(p_manifest) x
      WHERE x ->> 'kind' = 'ordbokene_cache' AND oc.article_id = (x -> 'args' ->> 'article_id')::bigint
        AND oc.dictionary_code = x -> 'args' ->> 'dictionary_code' FOR SHARE OF oc;
    IF p_continuation IS NOT NULL THEN
      SELECT id, status, claim_token, claimed_until, context_sha, entity_kind, entity_id
        INTO c_id, c_status, c_token, c_until, c_sha, c_kind, c_entity
        FROM private.d10_ai_review_continuation_v1 WHERE id = (p_continuation ->> 'id')::uuid FOR UPDATE;
    END IF;
  EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
    RAISE EXCEPTION 'AI_BASIS_BUSY: a writer of the basis is running - the publication gives way';
  END;
  PERFORM set_config('lock_timeout', v_old_timeout, true);

  IF p_continuation IS NOT NULL AND (c_id IS NULL OR c_status IS DISTINCT FROM 'reviewed' OR c_token IS DISTINCT FROM (p_continuation ->> 'token')::uuid
      OR c_until IS NULL OR c_until <= now() OR c_sha IS DISTINCT FROM p_continuation ->> 'context_sha') THEN
    RAISE EXCEPTION 'AI_CONTINUATION_NOT_OWNER: the continuation is not held by this call (or its basis differs)';
  END IF;
  -- the continuation must be the one of THIS expression (its own card), never another card's verdict
  IF p_continuation IS NOT NULL AND (c_kind IS DISTINCT FROM 'expression' OR c_entity IS DISTINCT FROM p_expression_id) THEN
    RAISE EXCEPTION 'AI_CONTINUATION_NOT_OWNER: the continuation belongs to another card (mismatch) - nothing written';
  END IF;

  -- the basis now = the basis the review saw (every read again, with the same function, after the locks)
  FOR v_entry IN SELECT x FROM jsonb_array_elements(p_manifest) x LOOP
    IF md5(private.d10_basis_rows_v1(v_entry ->> 'kind', v_entry -> 'args')::text) IS DISTINCT FROM v_entry ->> 'fp' THEN
      RAISE EXCEPTION 'AI_BASIS_CHANGED: % changed after the review read it', v_entry ->> 'kind';
    END IF;
  END LOOP;

  -- C-1207-21: the snapshot of every NAOB address of the reviewed basis (the current publication, unchanged since the
  -- review read it - checked above) goes into the evidence of each row: G7 later takes exactly this snapshot
  v_snap := (SELECT coalesce(jsonb_agg(DISTINCT jsonb_build_object('provider', 'NAOB', 'slug', p.slug,
                'source_html_sha256', p.source_html_sha256, 'source_fetched_at', p.source_fetched_at)), '[]'::jsonb)
             FROM private.naob_gloss_publications_v1 p
            WHERE p.slug IN (SELECT s ->> 'slug' FROM jsonb_array_elements(coalesce(p_translations, '[]'::jsonb)) t,
                               jsonb_array_elements(coalesce(t #> '{enrichment_evidence,source,sources}', '[]'::jsonb)) s
                              WHERE s ->> 'provider' = 'NAOB'
                             UNION SELECT s ->> 'slug' FROM jsonb_array_elements(coalesce(p_example #> '{enrichment_evidence,source,sources}', '[]'::jsonb)) s
                              WHERE s ->> 'provider' = 'NAOB'));
  IF jsonb_array_length(v_snap) > 0 THEN
    IF jsonb_typeof(p_translations) = 'array' THEN
      p_translations := (SELECT jsonb_agg(CASE WHEN t ? 'enrichment_evidence'
          THEN jsonb_set(t, '{enrichment_evidence,basis_snapshots}', v_snap) ELSE t END ORDER BY o)
        FROM jsonb_array_elements(p_translations) WITH ORDINALITY AS z(t, o));
    END IF;
    IF p_example IS NOT NULL AND p_example ? 'enrichment_evidence' THEN
      p_example := jsonb_set(p_example, '{enrichment_evidence,basis_snapshots}', v_snap);
    END IF;
  END IF;

  IF p_variant = 'v2' THEN v_res := to_jsonb(public.d10_publish_expression_enrichment_v2(p_expression_id, p_translations, p_example));
  ELSIF p_variant = 'v3' THEN v_res := to_jsonb(public.d10_publish_expression_enrichment_v3(p_expression_id, p_translations, p_example));
  ELSIF p_variant = 'v4' THEN v_res := to_jsonb(public.d10_publish_expression_enrichment_v4(p_expression_id, p_translations, p_example));
  ELSIF p_variant = 'v5' THEN v_res := to_jsonb(public.d10_publish_expression_enrichment_v5(p_expression_id, p_translations, p_example));
  ELSE v_res := to_jsonb(public.d10_publish_expression_example_v1(p_expression_id, p_example)); END IF;

  IF p_continuation IS NOT NULL THEN
    UPDATE private.d10_ai_review_continuation_v1
       SET status = 'closed', close_note = left(coalesce(p_continuation ->> 'note', 'written'), 500),
           claim_token = NULL, claimed_until = NULL, updated_at = now()
     WHERE id = c_id;
  END IF;
  -- C-1207-19 stage B: the fingerprints of this card's reads after the write (a later write of the same call compares
  -- with its own result)
  RETURN jsonb_build_object('ok', true, 'variant', p_variant, 'result', v_res, 'continuation_closed', p_continuation IS NOT NULL,
    'refreshed', private.d10_basis_refreshed_v1(p_manifest, NULL, p_expression_id));
END $fn$;

REVOKE ALL ON FUNCTION public.d10_publish_expression_guarded_v1(uuid, text, jsonb, jsonb, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_publish_expression_guarded_v1(uuid, text, jsonb, jsonb, jsonb, jsonb) TO service_role;
REVOKE ALL ON FUNCTION private.d10_basis_meta_v1(text, jsonb) FROM PUBLIC, anon, authenticated;
