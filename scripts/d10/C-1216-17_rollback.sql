-- rollback of C-1216-17
BEGIN;
DO $check$
DECLARE v text;
BEGIN
  SELECT md5(replace(p.prosrc, E'\r', '')) INTO v FROM pg_proc p WHERE p.oid = 'private.d10_leading_verb_confirmed_v1(uuid)'::regprocedure;
  IF v IS DISTINCT FROM 'e61516fb5341b18e8f28e9ed5c85ce8a' THEN RAISE EXCEPTION 'C1216_17_BASELINE_DIFFERS: %', v; END IF;
END $check$;
CREATE OR REPLACE FUNCTION private.d10_leading_verb_confirmed_v1(p_expression_id uuid) RETURNS boolean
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
COMMIT;
