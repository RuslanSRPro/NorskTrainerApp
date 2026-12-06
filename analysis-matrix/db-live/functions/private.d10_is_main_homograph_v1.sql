-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION private.d10_is_main_homograph_v1(p_lexeme_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT NOT EXISTS (
    SELECT 1 FROM public.lexemes o, public.lexemes l
    WHERE l.id = p_lexeme_id AND o.id <> l.id AND o.lemma = l.lemma AND coalesce(o.pos, '') = coalesce(l.pos, '')
      AND coalesce(o.homograph_key, '') < coalesce(l.homograph_key, ''))
$function$
