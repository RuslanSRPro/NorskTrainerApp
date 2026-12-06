-- live definition (pg_get_functiondef), overloads: 1

-- args: p_root_lexeme_id uuid, p_slugs text[]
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
  WHERE l.id = p_root_lexeme_id AND l.pos IN ('verb', 'noun', 'adjective');  -- C-1201-18: adjective roots too
  IF v_lemma IS NULL THEN RAISE EXCEPTION 'NAOB_FAMILY_ROOT_NOT_VERB_OR_NOUN'; END IF;
  v_lemma := lower(btrim(v_lemma));
  v_rule := CASE WHEN v_pos = 'verb' THEN 'd10_naob_family_v1' WHEN v_pos = 'adjective' THEN 'd10_naob_family_adjective_v1' ELSE 'd10_naob_family_noun_v1' END;
  IF v_pos IN ('noun', 'adjective') THEN  -- C-1201-18: forms of the adjective too
    -- C-1118-05: for the referenced articles («se ...» of a noun expression) only expressions with a form of the noun
    -- are compared: the card's own forms (lexeme_form_display_v2, bm) + the lemma, also with the genitive -s
    SELECT '(^|[^[:alpha:]])(' || string_agg(DISTINCT regexp_replace(f, '([^[:alnum:] ])', '\\\\\\1', 'g'), '|') ||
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
      SELECT lower(btrim(regexp_replace(g.expression_lemma, '\\s+', ' ', 'g'))) AS raw, g.*
      FROM public.naob_expression_glosses g
      WHERE g.naob_slug = ANY(p_slugs) AND g.stale_at IS NULL
    ), ok AS MATERIALIZED (
      SELECT private.d10_naob_expr_notation_v1(g.raw) AS expr, g.*
      FROM g
      -- C-1118-05: a noun takes every «uttrykk» of its own article (the page says they are its own, also «i hende»)
      WHERE (v_pos IN ('noun', 'adjective') OR g.raw LIKE v_lemma || ' %')
        AND g.raw !~ '_{2,}|\\?|…|\\.\\.\\.|[0-9]'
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
    IF v_id IS NULL THEN  -- C-1203-03: the same expression with / without en|ei|et is one catalog row
      SELECT e.id INTO v_id FROM public.expression_catalog e
      WHERE e.normalized_key = private.d10_catalog_resolve_key_v1(v_c.expr) LIMIT 1;
    END IF;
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
$function$
