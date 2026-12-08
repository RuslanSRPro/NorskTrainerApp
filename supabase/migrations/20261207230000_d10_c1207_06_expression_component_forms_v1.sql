-- 20261207230000_d10_c1207_06_expression_component_forms_v1.sql  (C-1207-06, decided 07.12.2026, quality v4, point D)
-- The forms of an expression's component, for the example target and the highlight check: only from a root with a
-- confirmed identity (private.lexeme360_expression_roots_v1, bound through a NAOB / Ordbøkene parent article - not the
-- legacy lemma guess), and only the forms already published for that root card from its own Ordbøkene (bm) article
-- (lexeme_form_display_v2). Before, the forms were looked up only in the articles of the expression's basis, so the
-- head verb of «ha godt av» / «føre tilbake til» had none and an inflected example stayed "uncertain". The worker picks
-- the root whose lemma is a word of the expression; several candidates -> no forms (never a guess). Read only. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.d10_expression_component_forms_v1(p_expression_ids uuid[])
RETURNS TABLE(expression_id uuid, root_lexeme_id uuid, lemma text, pos text, article_id bigint, form_key text,
  primary_values text[], alternative_values text[])
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF p_expression_ids IS NULL OR cardinality(p_expression_ids) > 200 THEN
    RAISE EXCEPTION 'INVALID_EXPRESSION_COMPONENT_FORMS_REQUEST';
  END IF;
  RETURN QUERY
  SELECT r.expression_id, r.root_lexeme_id, l.lemma, f.pos, f.article_id, f.form_key, f.primary_values, f.alternative_values
  FROM private.lexeme360_expression_roots_v1 r
  JOIN public.lexemes l ON l.id = r.root_lexeme_id AND coalesce(l.dictionary_status, 'active') = 'active'
  JOIN public.lexeme_form_display_v2 f ON f.lexeme_id = r.root_lexeme_id AND f.dictionary_code = 'bm'
  WHERE r.expression_id = ANY (p_expression_ids)
    AND r.source_kind IN ('naob_parent_article', 'ordbokene_parent_article')
  ORDER BY r.expression_id, r.root_lexeme_id, f.form_key;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_expression_component_forms_v1(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_expression_component_forms_v1(uuid[]) TO service_role;

-- Check (read-only): the function exists; a control expression with a verb root gets the forms of that verb
SELECT 'component forms function' AS object,
  to_regprocedure('public.d10_expression_component_forms_v1(uuid[])') IS NOT NULL AS ok
UNION ALL SELECT 'føre tilbake til: forms of the root verb føre (expected true when føre has published forms)',
  coalesce((SELECT bool_or(x.lemma = 'føre' AND x.pos = 'verb')
            FROM public.d10_expression_component_forms_v1(
              (SELECT array_agg(e.id) FROM public.expression_catalog e WHERE e.normalized_key = 'føre tilbake til')) x), false);
