-- live definition (pg_get_functiondef), overloads: 1

-- args: p_n integer
CREATE OR REPLACE FUNCTION public.d10_roman_v1(p_n integer)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT (ARRAY['I','II','III','IV','V','VI','VII','VIII','IX','X'])[p_n];
$function$
