-- live definition (pg_get_functiondef), overloads: 1

-- args: p_morph jsonb, p_form text
CREATE OR REPLACE FUNCTION public.construction_recognition_morph_has_form_v1(p_morph jsonb, p_form text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select exists(
  select 1 from jsonb_array_elements(coalesce(p_morph->'surviving_readings','[]'::jsonb)) r
  where r#>>'{features,VerbForm}'=p_form
) or p_morph#>>'{selected_features,VerbForm}'=p_form;
$function$
