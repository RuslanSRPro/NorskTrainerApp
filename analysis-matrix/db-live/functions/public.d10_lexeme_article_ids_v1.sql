-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.d10_lexeme_article_ids_v1(p_lexeme_id uuid)
 RETURNS bigint[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT coalesce(array_agg(DISTINCT a ORDER BY a), '{}'::bigint[])
  FROM (
    SELECT b.article_id AS a
    FROM private.authoritative_morphology_article_bindings_v2 b
    WHERE b.lexeme_id = p_lexeme_id AND b.is_active AND b.dictionary_code = 'bm'
    UNION
    SELECT unnest(ms.source_article_ids)
    FROM private.authoritative_morphology_snapshots_v2 ms
    WHERE ms.lexeme_id = p_lexeme_id AND ms.is_active
  ) x;
$function$
