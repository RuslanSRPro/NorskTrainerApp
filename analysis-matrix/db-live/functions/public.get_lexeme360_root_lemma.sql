-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lemma text
CREATE OR REPLACE FUNCTION public.get_lexeme360_root_lemma(p_lemma text)
 RETURNS TABLE(root_lemma text, root_lexeme_id uuid)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select root_lemma, lexeme_id as root_lexeme_id
  from expression_catalog
  where normalized_key = lower(trim(p_lemma))
  limit 1;
$function$
