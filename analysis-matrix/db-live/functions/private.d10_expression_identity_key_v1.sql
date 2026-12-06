-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_expression_identity_key_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
BEGIN
 NEW.normalized_key := regexp_replace(
   regexp_replace(lower(btrim(NEW.normalized_key)), '\\s+', ' ', 'g'), '^å ', '');
 RETURN NEW;
END $function$
