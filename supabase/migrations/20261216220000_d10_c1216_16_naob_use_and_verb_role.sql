-- C-1216-16 / M329-M330 (replaces C-1216-15, which was never applied): (1) the gloss read of the basis accepts node ids: a NAOB
-- link whose article was renumbered is followed by its node; (2) an expression with a noun root also gives the forms of its
-- leading verb, when the leading word is proven to be a verb there; (3) the node of an expression on the cached NAOB page is a
-- read of the basis (its examples). Apply BEFORE the workers; the reads of the present workers return what they did.
BEGIN;
SET LOCAL lock_timeout = '5s';

-- is the first word of the expression a verb IN it? «like tall», «bare hyggelig», «dette gir ikke brød» begin with another word
CREATE FUNCTION private.d10_leading_verb_confirmed_v1(p_expression_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  WITH e AS (
    SELECT x.id, x.lemma, x.raw_sources AS rs, split_part(regexp_replace(x.normalized_key, '^å +', ''), ' ', 1) AS w
    FROM public.expression_catalog x WHERE x.id = p_expression_id),
  texts AS (
    SELECT g.gloss_text AS t FROM e JOIN public.naob_expression_glosses g ON lower(btrim(g.expression_lemma)) = lower(btrim(e.lemma))
    WHERE g.stale_at IS NULL AND g.gloss_type = 'direct'
    UNION SELECT e.rs ->> 'definition_preview' FROM e
    UNION SELECT g ->> 'gloss' FROM e, jsonb_array_elements(CASE WHEN jsonb_typeof(e.rs -> 'glosses') = 'array' THEN e.rs -> 'glosses' ELSE '[]'::jsonb END) g
    WHERE g ->> 'type' = 'direct'),
  heads AS (
    SELECT lower(substring(regexp_replace(t, '^(\[[^\]]*\]|\([^)]*\)|[[:space:]])+', '') FROM '^[[:alpha:]]+')) AS h
    FROM texts WHERE t IS NOT NULL AND t !~* '^[[:space:]]*(se|jf\.?)[[:space:]]')
  SELECT EXISTS (SELECT 1 FROM e
    WHERE e.w <> ALL (ARRAY['dette', 'denne', 'disse', 'den', 'det', 'de', 'en', 'et', 'ei', 'så', 'for', 'om', 'bare', 'like'])
      -- the confirmed root is this word itself in another part of speech («styre og stell», «tro kan flytte fjell»)
      AND NOT EXISTS (SELECT 1 FROM private.lexeme360_expression_roots_v1 r JOIN public.lexemes l ON l.id = r.root_lexeme_id
        WHERE r.expression_id = e.id AND r.source_kind IN ('naob_parent_article', 'ordbokene_parent_article')
          AND coalesce(l.dictionary_status, 'active') = 'active' AND l.lemma = e.w AND l.pos <> 'verb')
      AND (NOT EXISTS (SELECT 1 FROM public.lexemes l WHERE l.lemma = e.w AND l.pos NOT IN ('verb', 'noun', 'expression')
             AND coalesce(l.dictionary_status, 'active') = 'active')
        -- a word that is also an adjective / adverb ...: the explanation of the expression begins with an infinitive
        OR EXISTS (SELECT 1 FROM heads WHERE EXISTS (SELECT 1 FROM public.lexemes l WHERE l.lemma = heads.h AND l.pos = 'verb'
             AND coalesce(l.dictionary_status, 'active') = 'active')
           AND NOT EXISTS (SELECT 1 FROM public.lexemes l WHERE l.lemma = heads.h AND l.pos NOT IN ('verb', 'expression')
             AND coalesce(l.dictionary_status, 'active') = 'active'))));
$fn$;
REVOKE ALL ON FUNCTION private.d10_leading_verb_confirmed_v1(uuid) FROM PUBLIC, anon, authenticated;

DO $patch$
DECLARE r record; v text; n text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('private.d10_basis_rows_v1(text,jsonb)', 'c7faa6fe8b57bc519ccc780641782a7f',
     E'        AND (NOT coalesce((p_args ->> ''with_link'')::boolean, false) OR g.reference_slug IS NOT NULL)',
     E'        AND (private.d10_basis_text_array_v1(p_args -> ''anchors'') IS NULL OR g.anchor_id = ANY (private.d10_basis_text_array_v1(p_args -> ''anchors'')))   -- C-1216-16\n        AND (NOT coalesce((p_args ->> ''with_link'')::boolean, false) OR g.reference_slug IS NOT NULL)'),
    ('private.d10_basis_rows_v1(text,jsonb)', NULL,
     E'  ELSIF p_kind = ''naob_search'' THEN',
     E'  ELSIF p_kind = ''naob_node'' THEN\n    -- C-1216-16: one expression node of the cached page (its explanations, examples, quotations), up to the next node\n    SELECT coalesce(jsonb_agg(jsonb_build_object(''slug'', q.k, ''node'', left(split_part(substr(q.html, q.p + 9, 60000), ''<div id="'', 1), 30000))), ''[]''::jsonb) INTO r\n    FROM (SELECT c.normalized_key AS k, c.html, position(''<div id="'' || (p_args ->> ''anchor_id'') || ''"'' IN c.html) AS p\n          FROM public.naob_article_cache c WHERE c.normalized_key = lower(btrim(p_args ->> ''slug'')) AND c.html IS NOT NULL) q\n    WHERE q.p > 0;\n  ELSIF p_kind = ''naob_search'' THEN'),
    ('private.d10_basis_manifest_keys_v1(jsonb)', '0dc4661ae2c6278345197f3e10970048',
     E'FROM e WHERE kind = ''naob_page''',
     E'FROM e WHERE kind IN (''naob_page'', ''naob_node'')'),
    ('public.d10_expression_component_forms_v1(uuid[])', 'f687d06e613b2397d11a4634d4658a97',
     E'        AND (ll.pos=''verb'' OR ll.lemma=ANY(string_to_array(e.normalized_key,'' ''))))',
     E'        AND (ll.pos=''verb'' OR (ll.lemma=ANY(string_to_array(e.normalized_key,'' '')) AND NOT private.d10_leading_verb_confirmed_v1(e.id))))   -- C-1216-16')
    ) AS w(f, expected, old, new) LOOP
    v := replace(pg_get_functiondef(r.f::regprocedure), E'\r', '');
    IF r.expected IS NOT NULL THEN
      SELECT md5(replace(p.prosrc, E'\r', '')) INTO n FROM pg_proc p WHERE p.oid = r.f::regprocedure;
      IF n IS DISTINCT FROM r.expected THEN RAISE EXCEPTION 'C1216_16_BASELINE_DIFFERS: % %', r.f, n; END IF;
    END IF;
    IF length(v) - length(replace(v, r.old, '')) <> length(r.old) THEN RAISE EXCEPTION 'C1216_16_PLACE_NOT_FOUND: % %', r.f, left(r.old, 60); END IF;
    EXECUTE replace(v, r.old, r.new);
  END LOOP;
END $patch$;
-- the read by node had no index
CREATE INDEX IF NOT EXISTS naob_expression_glosses_anchor_idx_v1 ON public.naob_expression_glosses (anchor_id);
COMMIT;
