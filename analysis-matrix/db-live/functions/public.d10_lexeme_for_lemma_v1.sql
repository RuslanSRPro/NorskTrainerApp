-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lemma text
CREATE OR REPLACE FUNCTION public.d10_lexeme_for_lemma_v1(p_lemma text)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT min(l.id::text)::uuid
  FROM public.lexemes l
  WHERE lower(l.lemma) = lower(btrim(p_lemma))
    AND coalesce(l.homograph_key, '') = ''
  HAVING count(*) = 1;
$function$
