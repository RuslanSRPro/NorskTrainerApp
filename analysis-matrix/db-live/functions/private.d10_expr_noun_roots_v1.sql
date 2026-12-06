-- live definition (pg_get_functiondef), overloads: 1

-- args: p_expression_id uuid
CREATE OR REPLACE FUNCTION private.d10_expr_noun_roots_v1(p_expression_id uuid)
 RETURNS TABLE(root_lexeme_id uuid, lemma text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT DISTINCT l.id, l.lemma
  FROM private.lexeme360_expression_roots_v1 b
  JOIN public.lexemes l ON l.id = b.root_lexeme_id AND l.pos = 'noun'
  WHERE b.expression_id = p_expression_id AND b.source_kind IN ('ordbokene_parent_article', 'naob_parent_article')
$function$
