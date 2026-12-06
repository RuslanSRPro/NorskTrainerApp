-- live definition (pg_get_functiondef), overloads: 1

-- args: p text
CREATE OR REPLACE FUNCTION public.d10_synonym_norm_text_v1(p text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  SELECT btrim(regexp_replace(lower(coalesce(p, '')), '[^a-zæøåéèêóòôüä]+', ' ', 'g'));
$function$
