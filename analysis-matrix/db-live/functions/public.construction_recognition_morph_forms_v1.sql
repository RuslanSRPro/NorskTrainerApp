-- live definition (pg_get_functiondef), overloads: 1

-- args: p_morph jsonb
CREATE OR REPLACE FUNCTION public.construction_recognition_morph_forms_v1(p_morph jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select coalesce(jsonb_agg(to_jsonb(form) order by form),'[]'::jsonb)
from (
  select distinct r#>>'{features,VerbForm}' form
  from jsonb_array_elements(coalesce(p_morph->'surviving_readings','[]'::jsonb)) r
  where r#>>'{features,VerbForm}' is not null
  union
  select p_morph#>>'{selected_features,VerbForm}' where p_morph#>>'{selected_features,VerbForm}' is not null
) x;
$function$
