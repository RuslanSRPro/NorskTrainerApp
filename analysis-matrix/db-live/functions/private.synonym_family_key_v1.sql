-- live definition (pg_get_functiondef), overloads: 1

-- args: at text, ai uuid, bt text, bi uuid
CREATE OR REPLACE FUNCTION private.synonym_family_key_v1(at text, ai uuid, bt text, bi uuid)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT md5(jsonb_build_array(least(at||':'||ai,bt||':'||bi),greatest(at||':'||ai,bt||':'||bi))::text)
$function$
