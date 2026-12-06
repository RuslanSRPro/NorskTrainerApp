-- live definition (pg_get_functiondef), overloads: 1

-- args: p_article_id bigint, p_dictionary_code text, p_lemma text
CREATE OR REPLACE FUNCTION public.d10_lexeme_for_article_v1(p_article_id bigint, p_dictionary_code text DEFAULT 'bm'::text, p_lemma text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT min(alias.lexeme_id::text)::uuid
  FROM public.lexeme_headword_aliases_v2 alias
  WHERE alias.dictionary_code = lower(btrim(coalesce(p_dictionary_code, 'bm')))
    AND alias.article_id = p_article_id
    AND alias.is_active
    AND (p_lemma IS NULL
      OR alias.normalized_headword = private.normalize_lexeme360_root_v1(p_lemma))
  HAVING count(DISTINCT alias.lexeme_id) = 1;
$function$
