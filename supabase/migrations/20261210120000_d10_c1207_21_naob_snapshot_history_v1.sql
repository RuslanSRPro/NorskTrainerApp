-- C-1207-21 (decided 10.12.2026): the NAOB article identity "at the approval" is taken from the snapshot the review saw.
-- Before: private.naob_article_identity_v1 keeps one row per (slug, sha) and a re-publication of the SAME snapshot moved
-- its source_fetched_at forward; the lookup "latest fetched not after the approval" then skipped the snapshot that was
-- current at the approval and took an older one (som et tent lys, job 736a9b18: lys_3 noun 8c7850 approved at 11:34,
-- re-fetched 12:25 -> the 8 Dec adjective snapshot without the node -> a false article_conflict).
--  * private.naob_publication_history_v1: every publication of an address appends (slug, sha, fetched_at, published_at =
--    the moment it was written to the database); nothing is overwritten. The current publications are recorded now.
--  * d10_naob_basis_identity_v1: an old fact with the sha of the reviewed snapshot (new approvals: basis_snapshots in the
--    evidence) -> exactly that identity; otherwise the publication current at the approval from the history
--    (published_at <= at); only before the history existed the old rule (fetched_at <= at) - the worker then uses an old
--    identity only when it contains the approved node (retire-policy).
--  * d10_basis_read_v1 naob_glosses rows carry their snapshot sha (a new snapshot under the same rows changes the basis);
--  * d10_publish_expression_guarded_v1 writes basis_snapshots (slug + sha + fetched_at of each NAOB address of the
--    reviewed basis) into the evidence of every published row.

CREATE TABLE IF NOT EXISTS private.naob_publication_history_v1 (
  id bigserial PRIMARY KEY,
  slug text NOT NULL,
  source_html_sha256 text NOT NULL,
  source_fetched_at timestamptz,
  published_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS naob_publication_history_v1_slug_time ON private.naob_publication_history_v1 (slug, published_at DESC);
REVOKE ALL ON TABLE private.naob_publication_history_v1 FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.d10_naob_publication_history_trg_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'private' AS $fn$
BEGIN
  INSERT INTO private.naob_publication_history_v1 (slug, source_html_sha256, source_fetched_at)
  VALUES (NEW.slug, NEW.source_html_sha256, NEW.source_fetched_at);
  RETURN NULL;
END $fn$;
DROP TRIGGER IF EXISTS zz_d10_naob_publication_history_v1 ON private.naob_gloss_publications_v1;
CREATE TRIGGER zz_d10_naob_publication_history_v1 AFTER INSERT OR UPDATE ON private.naob_gloss_publications_v1
  FOR EACH ROW EXECUTE FUNCTION private.d10_naob_publication_history_trg_v1();
-- the publications current now (they are available from now on; earlier moments use the old rule)
INSERT INTO private.naob_publication_history_v1 (slug, source_html_sha256, source_fetched_at)
SELECT p.slug, p.source_html_sha256, p.source_fetched_at FROM private.naob_gloss_publications_v1 p
WHERE NOT EXISTS (SELECT 1 FROM private.naob_publication_history_v1 h WHERE h.slug = p.slug);

CREATE OR REPLACE FUNCTION public.d10_naob_basis_identity_v1(p_items jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  SELECT coalesce(jsonb_object_agg(x.k, x.v), '{}'::jsonb)
  FROM (
    SELECT it->>'k' AS k,
      CASE WHEN nullif(it->>'sha', '') IS NOT NULL THEN
        -- the snapshot the review saw (recorded with the approval)
        (SELECT jsonb_build_object('identity', i.identity, 'sha', i.source_html_sha256, 'fetched_at', i.source_fetched_at, 'from', 'snapshot')
           FROM private.naob_article_identity_v1 i WHERE i.slug = it->>'slug' AND i.source_html_sha256 = it->>'sha')
      WHEN nullif(it->>'at', '') IS NOT NULL THEN
        coalesce(
          -- the publication current at the approval (history: what was in the database then)
          (SELECT jsonb_build_object('identity', i.identity, 'sha', h.source_html_sha256, 'fetched_at', h.source_fetched_at, 'from', 'history')
             FROM (SELECT * FROM private.naob_publication_history_v1 h0
                    WHERE h0.slug = it->>'slug' AND h0.published_at <= (it->>'at')::timestamptz
                    ORDER BY h0.published_at DESC, h0.id DESC LIMIT 1) h
             LEFT JOIN private.naob_article_identity_v1 i ON i.slug = h.slug AND i.source_html_sha256 = h.source_html_sha256),
          -- before the history: the old rule (the worker trusts it only when it contains the approved node)
          (SELECT jsonb_build_object('identity', i.identity, 'sha', i.source_html_sha256, 'fetched_at', i.source_fetched_at, 'from', 'fetched_at')
             FROM private.naob_article_identity_v1 i
            WHERE i.slug = it->>'slug' AND i.source_fetched_at <= (it->>'at')::timestamptz
            ORDER BY i.source_fetched_at DESC LIMIT 1))
      ELSE
        (SELECT jsonb_build_object('identity', i.identity, 'sha', p.source_html_sha256, 'fetched_at', p.source_fetched_at,
                  'native_anchors', coalesce((SELECT jsonb_agg(DISTINCT g.anchor_id)
                                                FROM public.naob_expression_glosses g
                                               WHERE g.naob_slug = p.slug AND g.source_html_sha256 = p.source_html_sha256
                                                 AND g.stale_at IS NULL AND g.anchor_id_source = 'naob' AND g.anchor_id IS NOT NULL), '[]'::jsonb))
                || CASE WHEN i.identity IS NULL THEN coalesce((
                     SELECT jsonb_build_object('cache_html', c.html)
                       FROM public.naob_article_cache c
                      WHERE c.normalized_key = p.slug
                        AND encode(sha256(convert_to(c.html, 'UTF8')), 'hex') = p.source_html_sha256), '{}'::jsonb)
                   ELSE '{}'::jsonb END
           FROM private.naob_gloss_publications_v1 p
           LEFT JOIN private.naob_article_identity_v1 i ON i.slug = p.slug AND i.source_html_sha256 = p.source_html_sha256
          WHERE p.slug = it->>'slug')
      END AS v
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_items) = 'array' THEN p_items ELSE '[]'::jsonb END) it
    WHERE coalesce(it->>'k', '') <> '' AND coalesce(it->>'slug', '') <> ''
  ) x WHERE x.v IS NOT NULL;
$fn$;
REVOKE ALL ON FUNCTION public.d10_naob_basis_identity_v1(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_basis_identity_v1(jsonb) TO service_role;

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
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'slug', g.naob_slug,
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
  RETURN jsonb_build_object('ok', true, 'variant', p_variant, 'result', v_res, 'continuation_closed', p_continuation IS NOT NULL);
END $fn$;

REVOKE ALL ON FUNCTION private.d10_basis_rows_v1(text, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.d10_publish_expression_guarded_v1(uuid, text, jsonb, jsonb, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_publish_expression_guarded_v1(uuid, text, jsonb, jsonb, jsonb, jsonb) TO service_role;
