-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION public.d10_expression_lemma_identity_v1(p_text text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT lower(regexp_replace(regexp_replace(btrim(normalize(coalesce(p_text,''),NFC)),
   '^å[[:space:]]+','','i'),'[[:space:]]+',' ','g'))
$function$
