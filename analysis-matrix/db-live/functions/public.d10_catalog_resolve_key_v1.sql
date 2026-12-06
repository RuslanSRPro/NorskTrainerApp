-- live definition (pg_get_functiondef), overloads: 1

-- args: p_key text
CREATE OR REPLACE FUNCTION public.d10_catalog_resolve_key_v1(p_key text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT private.d10_catalog_resolve_key_v1(p_key)
$function$
