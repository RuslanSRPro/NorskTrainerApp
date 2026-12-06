-- live definition (pg_get_functiondef), overloads: 1

-- args: p_token jsonb, p_evidence jsonb
CREATE OR REPLACE FUNCTION public.resolve_token_morphology_v1(p_token jsonb, p_evidence jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select public.resolve_morph_readings_v1(coalesce(p_token#>'{morphology,readings}','[]'::jsonb),coalesce(p_evidence,'[]'::jsonb));
$function$
