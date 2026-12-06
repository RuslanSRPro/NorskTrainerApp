-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_card_own_articles_v1(p_id uuid)
 RETURNS bigint[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT coalesce(array_agg(DISTINCT a ORDER BY a), '{}'::bigint[]) FROM (
    SELECT b.article_id a FROM private.authoritative_morphology_article_bindings_v2 b
    WHERE b.lexeme_id = p_id AND b.is_active AND b.dictionary_code = 'bm'
    UNION
    SELECT d.article_id FROM public.lexeme_form_display_v2 d WHERE d.lexeme_id = p_id AND d.dictionary_code = 'bm') s
$function$
