-- C-1216-17 / M331: the verb role of the leading word, checked on 2407 NAOB expressions outside the catalog: an inflected
-- adjective and a pair with a noun were taken for verbs. Such a word needs the positive proof (the explanation begins with an
-- infinitive). The word list stays as a second protection. SQL only.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $check$
DECLARE v text;
BEGIN
  SELECT md5(replace(p.prosrc, E'\r', '')) INTO v FROM pg_proc p WHERE p.oid = 'private.d10_leading_verb_confirmed_v1(uuid)'::regprocedure;
  IF v IS DISTINCT FROM '6b6c940c698fe493215ac780520748c8' THEN RAISE EXCEPTION 'C1216_17_BASELINE_DIFFERS: %', v; END IF;
END $check$;
CREATE OR REPLACE FUNCTION private.d10_leading_verb_confirmed_v1(p_expression_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
  WITH e AS (
    SELECT x.id, x.lemma, x.raw_sources AS rs, regexp_replace(x.normalized_key, '^å +', '') AS k, split_part(regexp_replace(x.normalized_key, '^å +', ''), ' ', 1) AS w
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
      AND ((NOT EXISTS (SELECT 1 FROM public.lexemes l WHERE l.lemma = e.w AND l.pos NOT IN ('verb', 'noun', 'expression')
             AND coalesce(l.dictionary_status, 'active') = 'active')
          -- C-1216-17: nor an inflected form of an adjective («klare stjerner», «varme hender», «åpne grenser»)
          AND NOT EXISTS (SELECT 1 FROM public.lexemes l JOIN public.lexeme_form_display_v2 f ON f.lexeme_id = l.id AND f.dictionary_code = 'bm'
             WHERE l.pos NOT IN ('verb', 'noun', 'expression') AND coalesce(l.dictionary_status, 'active') = 'active'
               AND e.w = ANY (f.primary_values || f.alternative_values))
          -- nor the first of a pair whose second word is no verb («by og bygd»)
          AND NOT EXISTS (SELECT 1 FROM regexp_matches(e.k, '^[^ ]+ og ([^ ]+)') p WHERE NOT EXISTS (SELECT 1 FROM public.lexemes l
             WHERE l.lemma = p[1] AND l.pos = 'verb' AND coalesce(l.dictionary_status, 'active') = 'active')))
        -- otherwise the explanation of the expression must begin with an infinitive
        OR EXISTS (SELECT 1 FROM heads WHERE EXISTS (SELECT 1 FROM public.lexemes l WHERE l.lemma = heads.h AND l.pos = 'verb'
             AND coalesce(l.dictionary_status, 'active') = 'active')
           AND NOT EXISTS (SELECT 1 FROM public.lexemes l WHERE l.lemma = heads.h AND l.pos NOT IN ('verb', 'expression')
             AND coalesce(l.dictionary_status, 'active') = 'active'))));
$fn$;
COMMIT;
