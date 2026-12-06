-- live definition (pg_get_functiondef), overloads: 1

-- args: p_token jsonb, p_pos text
CREATE OR REPLACE FUNCTION public.construction_recognition_token_has_source_pos_v1(p_token jsonb, p_pos text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select exists(
  select 1 from jsonb_array_elements(coalesce(p_token#>'{surface_resolution,candidates}','[]'::jsonb)) c
  where lower(coalesce(c->>'source_pos',''))=lower(p_pos)
);
$function$
