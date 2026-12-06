-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.d10_homograph_rank_v1(p_lexeme_id uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT CASE WHEN coalesce((SELECT l.homograph_key FROM public.lexemes l WHERE l.id = p_lexeme_id), '') = ''
              THEN 0 ELSE 1 END;
$function$
