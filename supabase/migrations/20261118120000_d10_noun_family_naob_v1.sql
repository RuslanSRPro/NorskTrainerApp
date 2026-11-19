-- 20261118120000_d10_noun_family_naob_v1.sql
-- C-1118-05 (agreed 18.11.2026; replaces C-1118-04, which was not applied). Family 360 of a NOUN works like the
-- family of a verb: taken by the source, in the same analysis, full verification and enrichment at the start of stage 2.
-- Found 18.11 (queries 619-626):
--   1. the NAOB family took only verb articles (worker: pos 'verb'; d10_naob_family_bind_v1: NAOB_FAMILY_ROOT_NOT_VERB,
--      expressions that START with the lemma): a noun had no NAOB expressions and no NAOB proverbs
--      (hånd: ~85 «uttrykk» on the page, 35 in the family, all via Ordbøkene);
--   2. a noun expression joined only with the AI answer "the noun is its core" (C-1117-11), which arrived after the job
--      (background classifier) - new noun candidates missed their own analysis. Query 625: of 1116 own expressions
--      1065 "core"; the 51 "not core" were proverbs and mostly wrong answers. Query 626: almost no garbage in the
--      dictionary families (gå 176, hånd 35), so no AI filter is needed at the input.
-- Changes (verb roots unchanged):
--   * public.d10_naob_family_bind_v3: = v1 for a verb (same rows, tested); for a noun every «uttrykk» of its NAOB
--     article(s), binding source_pos = noun. NAOB label «ordtak» -> category proverb, category_source naob_ordtak
--     (verbs and nouns; an existing expression keeps its old category in category_history);
--   * public.d10_naob_family_bind_v4: = v2 (prune in an Audit) over v3; naob-family-expressions-worker calls v4;
--   * private.d10_family_member_ok_v1 (guarded, 20261117180000): a noun root takes its bound expressions like a verb;
--   * public.d10_expr_category_record_v1 (guarded, 20261108100000): a category set by the source (naob_ordtak) is kept.
-- v1 / v2 bind stay (unused after deploy). job-orchestrator and the classifier are not changed.
-- Guards: stop if a live function is not the expected one (whitespace ignored). Re-run: BASE_CHANGED with the keys of
-- this version = already applied.
BEGIN;

DO $guard$
DECLARE v_key text;
BEGIN
  SELECT md5(regexp_replace(p.prosrc, '\s+', '', 'g')) INTO v_key FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'd10_expr_category_record_v1';
  IF v_key IS DISTINCT FROM '5bd6265655003d9cf9078579ff0e7ad1' THEN
    RAISE EXCEPTION 'BASE_CHANGED: public.d10_expr_category_record_v1 key % (this version: 7faf124a11d071898e4e7435528ac8f3)', v_key;
  END IF;
  SELECT md5(regexp_replace(p.prosrc, '\s+', '', 'g')) INTO v_key FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'private' AND p.proname = 'd10_family_member_ok_v1';
  IF v_key IS DISTINCT FROM '6f06cb3a6df2e9d71885893d05670596' THEN
    RAISE EXCEPTION 'BASE_CHANGED: private.d10_family_member_ok_v1 key % (this version: 6d5ad1c3659ec6d310b4e62f627d3d7a)', v_key;
  END IF;
END
$guard$;

-- C-1118-05: NAOB family of a verb (unchanged) or a noun; proverb by the NAOB label «ordtak»
CREATE OR REPLACE FUNCTION public.d10_naob_family_bind_v3(p_root_lexeme_id uuid, p_slugs text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_lemma text;
  v_c record;
  v_id uuid;
  v_glosses integer := 0;
  v_eligible integer := 0;
  v_matched integer := 0;
  v_inserted integer := 0;
  v_bound integer := 0;
  v_n integer;
  v_pos text;
  v_form_re text;
  v_proverb boolean;
  v_proverbs integer := 0;
  v_rule text;
BEGIN
  -- C-1118-05: a verb (unchanged: expressions that start with the verb) or a noun root
  SELECT l.lemma, l.pos::text INTO v_lemma, v_pos FROM public.lexemes l
  WHERE l.id = p_root_lexeme_id AND l.pos IN ('verb', 'noun');
  IF v_lemma IS NULL THEN RAISE EXCEPTION 'NAOB_FAMILY_ROOT_NOT_VERB_OR_NOUN'; END IF;
  v_lemma := lower(btrim(v_lemma));
  v_rule := CASE WHEN v_pos = 'verb' THEN 'd10_naob_family_v1' ELSE 'd10_naob_family_noun_v1' END;
  IF v_pos = 'noun' THEN
    -- C-1118-05: for the referenced articles («se ...» of a noun expression) only expressions with a form of the noun
    -- are compared: the card's own forms (lexeme_form_display_v2, bm) + the lemma, also with the genitive -s
    SELECT '(^|[^[:alpha:]])(' || string_agg(DISTINCT regexp_replace(f, '([^[:alnum:] ])', '\\\1', 'g'), '|') ||
           ')s?([^[:alpha:]]|$)'
    INTO v_form_re
    FROM (
      SELECT lower(btrim(x)) AS f
      FROM public.lexeme_form_display_v2 d, unnest(d.primary_values || d.alternative_values) AS x
      WHERE d.lexeme_id = p_root_lexeme_id AND d.dictionary_code = 'bm'
      UNION SELECT v_lemma
    ) forms WHERE f <> '';
  END IF;
  IF coalesce(cardinality(p_slugs), 0) = 0 THEN
    RETURN jsonb_build_object('ok', true, 'lemma', v_lemma, 'pos', v_pos, 'glosses', 0, 'eligible', 0);
  END IF;

  -- C-1113-15: glosses marked stale (no longer on the freshly extracted page, kept only for the synonym queue) are skipped
  SELECT count(*) INTO v_glosses FROM public.naob_expression_glosses g
  WHERE g.naob_slug = ANY(p_slugs) AND g.stale_at IS NULL;

  FOR v_c IN
    -- D10_naob_bind_speed_v1: every match key is computed ONCE per row (MATERIALIZED), not once per compared
    -- pair; the catalog rows of this verb are read once. Same rows, same order, same results as before.
    WITH g AS MATERIALIZED (
      SELECT lower(btrim(regexp_replace(g.expression_lemma, '\s+', ' ', 'g'))) AS raw, g.*
      FROM public.naob_expression_glosses g
      WHERE g.naob_slug = ANY(p_slugs) AND g.stale_at IS NULL
    ), ok AS MATERIALIZED (
      SELECT private.d10_naob_expr_notation_v1(g.raw) AS expr, g.*
      FROM g
      -- C-1118-05: a noun takes every «uttrykk» of its own article (the page says they are its own, also «i hende»)
      WHERE (v_pos = 'noun' OR g.raw LIKE v_lemma || ' %')
        AND g.raw !~ '_{2,}|\?|…|\.\.\.|[0-9]'
    ), agg0 AS MATERIALIZED (
      SELECT x.*, private.d10_expr_match_keys_v1(x.expr) AS keys,
        NOT EXISTS (SELECT 1 FROM jsonb_array_elements(x.glosses) d WHERE d->>'type' = 'direct') AS no_direct
      FROM (
        SELECT expr,
          jsonb_agg(jsonb_build_object('slug', naob_slug, 'anchor_id', anchor_id, 'type', gloss_type,
            'gloss', gloss_text, 'context', context_label, 'naob_form', raw) ORDER BY naob_slug, gloss_index, anchor_id) AS glosses,
          (array_agg(naob_slug ORDER BY naob_slug))[1] AS slug
        FROM ok GROUP BY expr) x
    ), refsrc AS MATERIALIZED (
      -- D10_naob_reference_v1: direct definitions in the referenced articles; keys once per gloss row
      SELECT g.naob_slug, g.anchor_id, g.gloss_text, g.context_label, lower(btrim(g.expression_lemma)) AS original,
        private.d10_expr_match_keys_v1(private.d10_naob_expr_notation_v1(g.expression_lemma)) AS keys
      FROM public.naob_expression_glosses g
      WHERE EXISTS (SELECT 1 FROM agg0 WHERE agg0.no_direct)
        AND g.gloss_type = 'direct' AND NOT (g.naob_slug = ANY (p_slugs)) AND g.stale_at IS NULL
        AND nullif(btrim(g.gloss_text), '') IS NOT NULL
        AND CASE WHEN v_pos = 'verb' THEN lower(btrim(g.expression_lemma)) LIKE v_lemma || ' %'
                 ELSE lower(btrim(g.expression_lemma)) ~ v_form_re END
    ), refs AS (
      SELECT a.expr, jsonb_agg(DISTINCT jsonb_build_object('slug', r.naob_slug, 'anchor_id', r.anchor_id, 'type', 'direct',
          'gloss', r.gloss_text, 'context', r.context_label, 'naob_form', a.expr,
          'naob_form_original', r.original, 'via_reference', true)) AS rg
      FROM agg0 a JOIN refsrc r ON r.keys && a.keys
      WHERE a.no_direct
      GROUP BY a.expr
    ), cand AS MATERIALIZED (
      SELECT c.id, c.is_ob, c.created_at, private.d10_expr_match_keys_v1(c.lemma) AS keys
      FROM (
        SELECT e.id, e.lemma, (e.expression_subtype::text = 'ordbokene_sub_article') AS is_ob, e.created_at
        FROM public.expression_catalog e WHERE e.root_lemma = v_lemma
        UNION
        SELECT e.id, e.lemma, (e.expression_subtype::text = 'ordbokene_sub_article'), e.created_at
        FROM private.lexeme360_expression_roots_v1 b JOIN public.expression_catalog e ON e.id = b.expression_id
        WHERE b.root_lexeme_id = p_root_lexeme_id) c
    )
    SELECT a0.expr, a0.glosses || coalesce(r.rg, '[]'::jsonb) AS glosses, a0.slug, a0.keys,
      (SELECT c.id FROM cand c WHERE c.keys && a0.keys
       ORDER BY c.is_ob DESC, c.created_at, c.id LIMIT 1) AS existing_id
    FROM agg0 a0 LEFT JOIN refs r ON r.expr = a0.expr
  LOOP
    v_eligible := v_eligible + 1;
    v_id := v_c.existing_id;
    -- C-1118-05 (agreed 18.11.2026): NAOB marks a proverb in the explanation with the label «ordtak»; the source
    -- decides the category (proverb), above the AI classifier (d10_expr_category_record_v1 keeps it)
    v_proverb := EXISTS (SELECT 1 FROM jsonb_array_elements(v_c.glosses) x
                         WHERE lower(coalesce(x->>'context', '')) ~ '(^|[^[:alpha:]])ordtak');
    IF v_proverb THEN v_proverbs := v_proverbs + 1; END IF;
    IF v_id IS NULL THEN
      SELECT e.id INTO v_id FROM public.expression_catalog e WHERE e.normalized_key = v_c.expr LIMIT 1;
    END IF;

    IF v_id IS NOT NULL THEN
      v_matched := v_matched + 1;
      UPDATE public.expression_catalog SET source_naob = true, updated_at = now()
      WHERE id = v_id AND source_naob IS DISTINCT FROM true;
      -- D10_naob_reference_v1: an expression that came from NAOB gets the (new) glosses, e.g. resolved references
      UPDATE public.expression_catalog
      SET raw_sources = raw_sources || jsonb_build_object('glosses', v_c.glosses), updated_at = now()
      WHERE id = v_id AND raw_sources->>'source' = 'NAOB' AND raw_sources->'glosses' IS DISTINCT FROM v_c.glosses;
      IF v_proverb THEN
        UPDATE public.expression_catalog SET
          category_history = category_history || CASE WHEN category IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(
            jsonb_build_object('category', category, 'source', category_source, 'replaced_at', now(),
              'replaced_by', 'naob_ordtak')) END,
          category = 'proverb', category_source = 'naob_ordtak', category_confidence = 'high',
          category_updated_at = now(), updated_at = now()
        WHERE id = v_id AND (category IS DISTINCT FROM 'proverb' OR category_source IS DISTINCT FROM 'naob_ordtak');
      END IF;
    ELSE
      BEGIN
        -- D10_naob_family_v3: values are converted to the real column types
        -- (source_urls is jsonb in production, enums, text ...) by jsonb_populate_record;
        -- columns not listed keep their defaults (id, created_at ...).
        INSERT INTO public.expression_catalog (lemma, display_form, normalized_key, language, pos,
          expression_subtype, root_lemma, source_ordbokene, source_manual, source_gemini, source_naob,
          source_wiktionary, source_urls, raw_sources, verification, confidence, verification_status,
          verification_tier, verification_evidence, updated_at,
          category, category_source, category_confidence, category_updated_at)
        SELECT r.lemma, r.display_form, r.normalized_key, r.language, r.pos,
          r.expression_subtype, r.root_lemma, r.source_ordbokene, r.source_manual, r.source_gemini, r.source_naob,
          r.source_wiktionary, r.source_urls, r.raw_sources, r.verification, r.confidence, r.verification_status,
          r.verification_tier, r.verification_evidence, r.updated_at,
          r.category, r.category_source, r.category_confidence, r.category_updated_at
        FROM jsonb_populate_record(NULL::public.expression_catalog, jsonb_build_object(
          'lemma', v_c.expr, 'display_form', v_c.expr, 'normalized_key', v_c.expr,
          'language', 'no', 'pos', 'expression', 'expression_subtype', 'naob_expression',
          'root_lemma', v_lemma,
          'source_ordbokene', false, 'source_manual', false, 'source_gemini', false,
          'source_naob', true, 'source_wiktionary', false,
          'source_urls', jsonb_build_array('https://naob.no/ordbok/' || v_c.slug),
          'raw_sources', jsonb_build_object('source', 'NAOB', 'source_type', 'uttrykk', 'root_lemma', v_lemma,
            'glosses', v_c.glosses, 'rule', v_rule),
          'category', CASE WHEN v_proverb THEN 'proverb' END,
          'category_source', CASE WHEN v_proverb THEN 'naob_ordtak' END,
          'category_confidence', CASE WHEN v_proverb THEN 'high' END,
          'category_updated_at', CASE WHEN v_proverb THEN now() END,
          'verification', 'needs_review', 'confidence', 'medium',
          'verification_status', 'candidate', 'verification_tier', 'candidate',
          'verification_evidence', jsonb_build_object('source', 'NAOB', 'evidence_type', 'uttrykk',
            'naob_slugs', to_jsonb(p_slugs), 'source_url', 'https://naob.no/ordbok/' || v_c.slug),
          'updated_at', now())) r
        RETURNING id INTO v_id;
        v_inserted := v_inserted + 1;
      EXCEPTION WHEN unique_violation THEN
        SELECT e.id INTO v_id FROM public.expression_catalog e WHERE e.normalized_key = v_c.expr LIMIT 1;
        IF v_id IS NULL THEN RAISE; END IF;
        v_matched := v_matched + 1;
      END;
    END IF;

    INSERT INTO private.lexeme360_expression_roots_v1 AS b
      (expression_id, root_lexeme_id, source_kind, dictionary_code, source_article_id, source_pos, evidence)
    VALUES (v_id, p_root_lexeme_id, 'naob_parent_article', 'naob', NULL, v_pos,
      jsonb_build_object('naob', jsonb_build_object('slugs', p_slugs, 'glosses', v_c.glosses,
        'rule', v_rule)))
    ON CONFLICT (expression_id, root_lexeme_id) DO UPDATE
      SET evidence = b.evidence || jsonb_build_object('naob', jsonb_build_object('slugs', p_slugs,
            'glosses', v_c.glosses, 'rule', v_rule)),
          updated_at = clock_timestamp();
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_bound := v_bound + v_n;
  END LOOP;

  RETURN jsonb_build_object('ok', true, 'lemma', v_lemma, 'pos', v_pos, 'slugs', p_slugs, 'glosses', v_glosses,
    'eligible', v_eligible, 'matched_existing', v_matched, 'inserted', v_inserted, 'bound', v_bound,
    'proverbs', v_proverbs);
END;
$function$;

-- C-1118-05: v2 (prune in an Audit) over v3
CREATE OR REPLACE FUNCTION public.d10_naob_family_bind_v4(p_root_lexeme_id uuid, p_slugs text[], p_prune boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_start timestamptz := clock_timestamp();
  v_res jsonb;
  v_n integer := 0;
  v_removed jsonb := '[]'::jsonb;
BEGIN
  v_res := public.d10_naob_family_bind_v3(p_root_lexeme_id, p_slugs);
  IF NOT coalesce(p_prune, false) THEN
    RETURN v_res;
  END IF;

  WITH gone AS (
    DELETE FROM private.lexeme360_expression_roots_v1 b
    WHERE b.root_lexeme_id = p_root_lexeme_id
      AND b.source_kind = 'naob_parent_article'
      AND b.updated_at < v_start
    RETURNING b.*
  ), saved AS (
    INSERT INTO private.d10_naob_bind_prune_backup_v1 (root_lexeme_id, row_data)
    SELECT g.root_lexeme_id, to_jsonb(g) FROM gone g
    RETURNING 1
  )
  SELECT count(*), coalesce(jsonb_agg(coalesce(e.lemma, g.expression_id::text) ORDER BY e.lemma), '[]'::jsonb)
  INTO v_n, v_removed
  FROM gone g
  LEFT JOIN public.expression_catalog e ON e.id = g.expression_id;

  RETURN v_res || jsonb_build_object('pruned', v_n, 'pruned_expressions', v_removed);
END;
$function$;

-- C-1118-05 (guarded above): a noun root takes its family like a verb root
CREATE OR REPLACE FUNCTION private.d10_family_member_ok_v1(p_root_pos text, p_root_lexeme_id uuid, p_expression_id uuid)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
BEGIN
  -- C-1118-05 (agreed 18.11.2026, queries 625 / 626): a NOUN root takes its family like a verb root - every expression
  -- bound from its own dictionary article (Ordbøkene sub-article of the article, NAOB «uttrykk» of its page). The AI
  -- answer "the noun is the core" (C-1117-11) is no longer required: 1065 of 1116 own expressions were "core", the
  -- "not core" ones were proverbs (category «Прислів'я», shown by the setting) and mostly wrong answers (vann i kneet,
  -- stifte familie, ta plass). The verdicts stay in private.d10_expr_noun_core_v1 (unused). Other parts of speech: no family.
  RETURN p_root_pos IN ('verb', 'noun');
END $$;

-- C-1118-05 (guarded above): a category set by the source (naob_ordtak) is kept
CREATE OR REPLACE FUNCTION public.d10_expr_category_record_v1(p_results jsonb, p_model text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $$
DECLARE
  r record;
  q private.d10_expr_category_queue_v1;
  e record;
  v_outcome text;
  v_n jsonb := '{}'::jsonb;
BEGIN
  FOR r IN SELECT * FROM jsonb_to_recordset(coalesce(p_results, '[]'::jsonb)) AS x(id uuid, category text, confidence text, error text)
  LOOP
    SELECT * INTO q FROM private.d10_expr_category_queue_v1 WHERE expression_id = r.id FOR UPDATE;
    CONTINUE WHEN NOT FOUND;
    SELECT id, category, category_source INTO e FROM public.expression_catalog WHERE id = r.id FOR UPDATE;
    IF r.error IS NOT NULL OR r.category IS NULL THEN
      UPDATE private.d10_expr_category_queue_v1 SET status = CASE WHEN attempts >= 3 THEN 'failed' ELSE 'pending' END,
        lease_until = NULL, last_error = left(coalesce(r.error, 'no_answer'), 300) WHERE expression_id = r.id;
      v_outcome := 'retry';
    -- C-1118-05: a category set by the source (NAOB label «ordtak» -> proverb) is not changed by the AI
    ELSIF e.category_source = 'naob_ordtak' THEN
      v_outcome := 'source_kept';
    ELSIF r.category = 'unsure' OR NOT private.d10_expr_category_allowed_v1(r.category) THEN
      v_outcome := 'review_unsure';
    ELSIF q.reason = 'missing' THEN
      IF e.category IS NULL THEN
        UPDATE public.expression_catalog SET category = r.category, category_source = 'ai', category_confidence = r.confidence,
          category_updated_at = now() WHERE id = r.id;
        v_outcome := 'set';
      ELSE
        v_outcome := 'already_set';
      END IF;
    ELSIF r.category = e.category THEN
      UPDATE public.expression_catalog SET category_confidence = r.confidence, category_updated_at = now() WHERE id = r.id;
      v_outcome := 'confirmed';
    ELSIF r.confidence = 'high' THEN
      UPDATE public.expression_catalog SET
        category_history = category_history || jsonb_build_array(jsonb_build_object('category', e.category,
          'source', e.category_source, 'replaced_at', now(), 'replaced_by', p_model)),
        category = r.category, category_source = 'ai', category_confidence = r.confidence, category_updated_at = now()
      WHERE id = r.id;
      v_outcome := 'changed';
    ELSE
      v_outcome := 'review_disagree';
    END IF;
    IF v_outcome <> 'retry' THEN
      UPDATE private.d10_expr_category_queue_v1 SET
        status = CASE WHEN v_outcome LIKE 'review%' THEN 'review' ELSE 'done' END,
        ai_answer = r.category, ai_confidence = r.confidence, ai_model = p_model, outcome = v_outcome,
        lease_until = NULL, finished_at = now(), last_error = NULL
      WHERE expression_id = r.id;
    END IF;
    v_n := jsonb_set(v_n, ARRAY[v_outcome], to_jsonb(coalesce((v_n->>v_outcome)::integer, 0) + 1));
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'outcomes', v_n);
END $$;

REVOKE ALL ON FUNCTION public.d10_naob_family_bind_v3(uuid, text[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_family_bind_v3(uuid, text[]) TO service_role;
REVOKE ALL ON FUNCTION public.d10_naob_family_bind_v4(uuid, text[], boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_family_bind_v4(uuid, text[], boolean) TO service_role;

COMMIT;

SELECT 'C-1118-05 ok: NAOB family for nouns, proverbs by ordtak, noun family like verb family' AS result;
