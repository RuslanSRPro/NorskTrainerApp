-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION private.d10_expression_spellings_loose_v1(p_text text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
 SELECT coalesce(array_agg(DISTINCT public.d10_expression_lemma_identity_v1(x)),'{}') FROM unnest(private.d10_expression_spellings_v1(p_text)) x;
$function$
