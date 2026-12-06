-- live definition (pg_get_functiondef), overloads: 1

-- args: value text
CREATE OR REPLACE FUNCTION private.normalize_lexeme360_root_v1(value text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
  select nullif(
    btrim(
      regexp_replace(
        lower(coalesce(value, '')),
        '^å[[:space:]]+',
        ''
      )
    ),
    ''
  );
$function$
