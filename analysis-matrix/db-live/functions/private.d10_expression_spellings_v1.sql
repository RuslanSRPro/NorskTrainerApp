-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION private.d10_expression_spellings_v1(p_text text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT coalesce(array_agg(x),'{}') FROM jsonb_array_elements_text(private.d10_identity_variant_info_v2(p_text)->'spellings') x;
$function$
