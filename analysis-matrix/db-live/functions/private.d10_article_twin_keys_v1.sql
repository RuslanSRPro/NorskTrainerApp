-- live definition (pg_get_functiondef), overloads: 1

-- args: p_key text
CREATE OR REPLACE FUNCTION private.d10_article_twin_keys_v1(p_key text)
 RETURNS text[]
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE k text := lower(btrim(coalesce(p_key, '')));
BEGIN
  IF k ~ '^(en|ei|et)[[:space:]]+' THEN
    k := btrim(regexp_replace(k, '^(en|ei|et)[[:space:]]+', ''));
    IF k ~ '[[:space:]]' THEN RETURN ARRAY[k]; END IF;
    RETURN ARRAY[]::text[];
  END IF;
  IF k ~ '[[:space:]]' THEN RETURN ARRAY['en ' || k, 'ei ' || k, 'et ' || k]; END IF;
  RETURN ARRAY[]::text[];
END $function$
