-- C-1207-19 stage A (decided 10.12.2026): the publication of an expression checks, INSIDE its own transaction, that the
-- basis the review saw is still the current basis and (for a kept review verdict) that the review continuation is
-- still owned by the publishing call.
--  * d10_basis_read_v1(kind, args): every read of the expression basis returns its rows AND their fingerprint from ONE
--    query (one snapshot: the read functions are STABLE). The worker keeps {kind, args, fp} of every read (manifest).
--  * d10_publish_expression_guarded_v1: locks the keys of the manifest (exclusive, lock_timeout 200 ms < deadlock_timeout,
--    so a publication gives way: AI_BASIS_BUSY), locks the rows read by key (expression FOR UPDATE, roots and the article
--    cache FOR SHARE), checks the continuation (AI_CONTINUATION_NOT_OWNER), recomputes every fingerprint with the same
--    function (AI_BASIS_CHANGED), then calls the existing variant function and closes the continuation - all or nothing.
--  * writers of the sets a read can gain or lose rows in take the same keys SHARED from statement triggers (writers do
--    not block each other); a write either commits before the recheck (seen -> AI_BASIS_CHANGED) or waits for the
--    publication to commit. A writer transaction takes at most 48 exact keys; beyond that one key for the whole kind.
-- Families: gl_lemma, gl_slug (NAOB glosses and the publications of an address), syn (synonym hints by target text),
-- oc (Ordbøkene candidates by article), sc (the Ordbøkene check of an expression, by expression), cc (AI content of a card).

CREATE OR REPLACE FUNCTION private.d10_basis_key_v1(p_family text, p_value text)
RETURNS bigint LANGUAGE sql IMMUTABLE AS $fn$
  SELECT pg_catalog.hashtextextended('d10basis:' || p_family || ':' || coalesce(p_value, ''), 20261210);
$fn$;

-- writers: shared keys, budget 48 exact keys per transaction, then one key for the whole family
CREATE OR REPLACE FUNCTION private.d10_basis_writer_lock_v1(p_family text, p_values text[])
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'private' AS $fn$
DECLARE v text[]; n integer; x text;
BEGIN
  IF coalesce(current_setting('d10basis.all_' || p_family, true), '') = '1' THEN RETURN; END IF;
  v := ARRAY(SELECT DISTINCT y FROM unnest(p_values) y WHERE y IS NOT NULL ORDER BY 1);
  IF coalesce(cardinality(v), 0) = 0 THEN RETURN; END IF;
  n := coalesce(nullif(current_setting('d10basis.n', true), '')::integer, 0);
  IF n + cardinality(v) > 48 THEN
    PERFORM pg_advisory_xact_lock_shared(private.d10_basis_key_v1(p_family, '*'));
    PERFORM set_config('d10basis.all_' || p_family, '1', true);
    RETURN;
  END IF;
  FOREACH x IN ARRAY v LOOP PERFORM pg_advisory_xact_lock_shared(private.d10_basis_key_v1(p_family, x)); END LOOP;
  PERFORM set_config('d10basis.n', (n + cardinality(v))::text, true);
END $fn$;

-- ---------------------------------------------------------------- writer triggers (statement level, transition tables)
CREATE OR REPLACE FUNCTION private.d10_basis_trg_glosses_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    PERFORM private.d10_basis_writer_lock_v1('gl_lemma', ARRAY(SELECT lower(btrim(r.expression_lemma)) FROM new_rows r));
    PERFORM private.d10_basis_writer_lock_v1('gl_slug', ARRAY(SELECT r.naob_slug FROM new_rows r));
  END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM private.d10_basis_writer_lock_v1('gl_lemma', ARRAY(SELECT lower(btrim(r.expression_lemma)) FROM old_rows r));
    PERFORM private.d10_basis_writer_lock_v1('gl_slug', ARRAY(SELECT r.naob_slug FROM old_rows r));
  END IF;
  RETURN NULL;
END $fn$;

-- a new publication of an address changes which of its glosses are current: the address and every lemma under it
CREATE OR REPLACE FUNCTION private.d10_basis_trg_gloss_publications_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE s text[];
BEGIN
  IF TG_OP = 'INSERT' THEN s := ARRAY(SELECT r.slug FROM new_rows r);
  ELSIF TG_OP = 'UPDATE' THEN s := ARRAY(SELECT r.slug FROM new_rows r UNION SELECT r.slug FROM old_rows r);
  ELSE s := ARRAY(SELECT r.slug FROM old_rows r); END IF;
  PERFORM private.d10_basis_writer_lock_v1('gl_slug', s);
  PERFORM private.d10_basis_writer_lock_v1('gl_lemma', ARRAY(SELECT DISTINCT lower(btrim(g.expression_lemma))
    FROM public.naob_expression_glosses g WHERE g.naob_slug = ANY (s)));
  RETURN NULL;
END $fn$;

CREATE OR REPLACE FUNCTION private.d10_basis_trg_synonym_hints_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    PERFORM private.d10_basis_writer_lock_v1('syn', ARRAY(SELECT lower(r.target_text) FROM new_rows r)); END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM private.d10_basis_writer_lock_v1('syn', ARRAY(SELECT lower(r.target_text) FROM old_rows r)); END IF;
  RETURN NULL;
END $fn$;

CREATE OR REPLACE FUNCTION private.d10_basis_trg_ordbokene_candidates_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    PERFORM private.d10_basis_writer_lock_v1('oc', ARRAY(SELECT r.candidate_article_id::text FROM new_rows r)); END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM private.d10_basis_writer_lock_v1('oc', ARRAY(SELECT r.candidate_article_id::text FROM old_rows r)); END IF;
  RETURN NULL;
END $fn$;

-- only the Ordbøkene checks feed the basis of an expression; the key is the expression of the check's item
CREATE OR REPLACE FUNCTION private.d10_basis_trg_source_checks_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    PERFORM private.d10_basis_writer_lock_v1('sc', ARRAY(SELECT i.expression_id::text FROM new_rows r
      JOIN public.lexeme_processing_items i ON i.id = r.item_id WHERE r.source = 'Ordbokene' AND i.expression_id IS NOT NULL)); END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') THEN
    PERFORM private.d10_basis_writer_lock_v1('sc', ARRAY(SELECT i.expression_id::text FROM old_rows r
      JOIN public.lexeme_processing_items i ON i.id = r.item_id WHERE r.source = 'Ordbokene' AND i.expression_id IS NOT NULL)); END IF;
  RETURN NULL;
END $fn$;

-- an item moved to (or away from) an expression changes which checks are that expression's (row trigger, rare)
CREATE OR REPLACE FUNCTION private.d10_basis_trg_item_expression_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  PERFORM private.d10_basis_writer_lock_v1('sc', ARRAY[OLD.expression_id::text, NEW.expression_id::text]);
  RETURN NULL;
END $fn$;

CREATE OR REPLACE FUNCTION private.d10_basis_trg_card_content_v1() RETURNS trigger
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

DO $do$
DECLARE t record;
BEGIN
  FOR t IN SELECT * FROM (VALUES
    ('public.naob_expression_glosses', 'private.d10_basis_trg_glosses_v1'),
    ('private.naob_gloss_publications_v1', 'private.d10_basis_trg_gloss_publications_v1'),
    ('public.synonym_candidate_queue', 'private.d10_basis_trg_synonym_hints_v1'),
    ('public.ordbokene_expression_candidates', 'private.d10_basis_trg_ordbokene_candidates_v1'),
    ('public.lexeme_source_checks', 'private.d10_basis_trg_source_checks_v1'),
    ('public.entity_translations', 'private.d10_basis_trg_card_content_v1'),
    ('public.entity_examples', 'private.d10_basis_trg_card_content_v1')) AS x(tbl, fn)
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS zz_d10_basis_ins_v1 ON %s', t.tbl);
    EXECUTE format('DROP TRIGGER IF EXISTS zz_d10_basis_upd_v1 ON %s', t.tbl);
    EXECUTE format('DROP TRIGGER IF EXISTS zz_d10_basis_del_v1 ON %s', t.tbl);
    EXECUTE format('CREATE TRIGGER zz_d10_basis_ins_v1 AFTER INSERT ON %s REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION %s()', t.tbl, t.fn);
    EXECUTE format('CREATE TRIGGER zz_d10_basis_upd_v1 AFTER UPDATE ON %s REFERENCING OLD TABLE AS old_rows NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION %s()', t.tbl, t.fn);
    EXECUTE format('CREATE TRIGGER zz_d10_basis_del_v1 AFTER DELETE ON %s REFERENCING OLD TABLE AS old_rows FOR EACH STATEMENT EXECUTE FUNCTION %s()', t.tbl, t.fn);
  END LOOP;
END $do$;
DROP TRIGGER IF EXISTS zz_d10_basis_item_expression_v1 ON public.lexeme_processing_items;
CREATE TRIGGER zz_d10_basis_item_expression_v1 AFTER UPDATE OF expression_id ON public.lexeme_processing_items
  FOR EACH ROW WHEN (OLD.expression_id IS DISTINCT FROM NEW.expression_id) EXECUTE FUNCTION private.d10_basis_trg_item_expression_v1();

-- ---------------------------------------------------------------- the reads of the expression basis
CREATE OR REPLACE FUNCTION private.d10_basis_text_array_v1(p jsonb) RETURNS text[] LANGUAGE sql IMMUTABLE AS $fn$
  SELECT CASE WHEN jsonb_typeof(p) = 'array' THEN ARRAY(SELECT jsonb_array_elements_text(p)) END;
$fn$;

-- the rows of one read, as a canonical jsonb array (fixed columns, fixed order); the same function serves the read and
-- the recheck of the publication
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
        'reference_slug', g.reference_slug, 'reference_anchor_id', g.reference_anchor_id) AS x,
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

CREATE OR REPLACE FUNCTION public.d10_basis_read_v1(p_kind text, p_args jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v jsonb;
BEGIN
  v := private.d10_basis_rows_v1(p_kind, p_args);
  RETURN jsonb_build_object('kind', p_kind, 'args', p_args, 'rows', v, 'fp', md5(v::text));
END $fn$;

-- ---------------------------------------------------------------- the guarded publication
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
    UNION SELECT 'cc', 'e:' || (a ->> 'expression_id') FROM e WHERE kind = 'card_content'),
  fam AS (SELECT DISTINCT family FROM k UNION
          SELECT 'gl_lemma' FROM e WHERE kind IN ('naob_glosses') UNION SELECT 'gl_slug' FROM e WHERE kind IN ('naob_glosses', 'naob_gloss_ids'))
  SELECT coalesce(array_agg(DISTINCT key ORDER BY key), '{}') FROM (
    SELECT private.d10_basis_key_v1(family, value) AS key FROM k WHERE value IS NOT NULL
    UNION SELECT private.d10_basis_key_v1(family, '*') FROM fam) z;
$fn$;

CREATE OR REPLACE FUNCTION public.d10_publish_expression_guarded_v1(p_expression_id uuid, p_variant text,
  p_translations jsonb, p_example jsonb, p_manifest jsonb, p_continuation jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_key bigint; v_entry jsonb; v_old_timeout text; v_res jsonb;
  c_id uuid; c_status text; c_token uuid; c_until timestamptz; c_sha text;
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
      SELECT id, status, claim_token, claimed_until, context_sha INTO c_id, c_status, c_token, c_until, c_sha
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

  -- the basis now = the basis the review saw (every read again, with the same function, after the locks)
  FOR v_entry IN SELECT x FROM jsonb_array_elements(p_manifest) x LOOP
    IF md5(private.d10_basis_rows_v1(v_entry ->> 'kind', v_entry -> 'args')::text) IS DISTINCT FROM v_entry ->> 'fp' THEN
      RAISE EXCEPTION 'AI_BASIS_CHANGED: % changed after the review read it', v_entry ->> 'kind';
    END IF;
  END LOOP;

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

REVOKE ALL ON FUNCTION public.d10_basis_read_v1(text, jsonb),
  public.d10_publish_expression_guarded_v1(uuid, text, jsonb, jsonb, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_basis_read_v1(text, jsonb),
  public.d10_publish_expression_guarded_v1(uuid, text, jsonb, jsonb, jsonb, jsonb) TO service_role;
REVOKE ALL ON FUNCTION private.d10_basis_rows_v1(text, jsonb), private.d10_basis_manifest_keys_v1(jsonb),
  private.d10_basis_writer_lock_v1(text, text[]) FROM PUBLIC, anon, authenticated;
