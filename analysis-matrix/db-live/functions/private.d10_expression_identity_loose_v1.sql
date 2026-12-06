-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION private.d10_expression_identity_loose_v1(p_text text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT btrim(regexp_replace(regexp_replace(public.d10_expression_lemma_identity_v1(p_text), '[\\[\\]()]', '', 'g'), '\\s+', ' ', 'g'))
$function$
