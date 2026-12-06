-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.get_lexeme360_root_options_v1(p_lexeme_id uuid)
 RETURNS TABLE(root_lexeme_id uuid, lemma text, pos text, article_id text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
SELECT root.id,root.lemma,root.pos,
  root.verification_evidence->'Ordbokene'->>'article_id'
FROM private.lexeme360_roots_for_lexeme_v2(p_lexeme_id) family
JOIN public.lexemes root ON root.id=family.root_lexeme_id
ORDER BY root.lemma,root.pos,root.id;
$function$
