-- live definition (pg_get_functiondef), overloads: 1

-- args: p_article_id bigint
CREATE OR REPLACE FUNCTION public.d10_expr_resolver_head_card_v1(p_article_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT jsonb_build_object('lexeme_id', l.id, 'lemma', l.lemma, 'pos', l.pos)
  FROM public.lexemes l
  WHERE l.id IN (
      SELECT b.lexeme_id FROM private.authoritative_morphology_article_bindings_v2 b
      WHERE b.article_id = p_article_id AND b.is_active AND b.dictionary_code = 'bm'
      UNION
      SELECT ms.lexeme_id FROM private.authoritative_morphology_snapshots_v2 ms
      WHERE ms.is_active AND p_article_id = ANY (ms.source_article_ids)
      UNION
      SELECT public.d10_lexeme_for_article_v1(p_article_id, 'bm'::text, NULL::text))
    AND coalesce(l.pos, '') NOT IN ('', 'expression', 'unknown')
  ORDER BY (coalesce(l.dictionary_status, '') = 'active') DESC, l.created_at, l.id
  LIMIT 1;
$function$
