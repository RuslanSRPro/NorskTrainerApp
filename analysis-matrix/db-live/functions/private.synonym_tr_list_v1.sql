-- live definition (pg_get_functiondef), overloads: 1

-- args: p text
CREATE OR REPLACE FUNCTION private.synonym_tr_list_v1(p text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  SELECT coalesce(array_agg(t ORDER BY o), '{}'::text[])
  FROM (SELECT DISTINCT ON (lower(t)) t, o
        FROM (SELECT btrim(s.t) t, s.o FROM regexp_split_to_table(coalesce(p, ''), '\\s*[,;/]\\s*') WITH ORDINALITY s(t, o)) z
        WHERE t <> '' ORDER BY lower(t), o) w;
$function$
