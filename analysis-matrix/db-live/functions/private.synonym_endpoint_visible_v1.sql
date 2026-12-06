-- live definition (pg_get_functiondef), overloads: 1

-- args: t text, i uuid
CREATE OR REPLACE FUNCTION private.synonym_endpoint_visible_v1(t text, i uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT EXISTS(SELECT 1 FROM public.lexemes l WHERE l.id=CASE WHEN t='lexeme' THEN i ELSE
  (SELECT x.lexeme_id FROM public.expression_catalog x WHERE x.id=i) END
  AND l.dictionary_status IS DISTINCT FROM 'excluded')
$function$
