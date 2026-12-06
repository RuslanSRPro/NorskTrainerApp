-- live definition (pg_get_functiondef), overloads: 1

-- args: p_features jsonb
CREATE OR REPLACE FUNCTION public.morph_agreement_constraints_v1(p_features jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_strip_nulls(jsonb_build_object(
  'Number',p_features->>'Number',
  'Definite',p_features->>'Definite',
  'Gender',case when p_features->>'Number'='Plur' then null else coalesce(p_features->>'AgreementGender',p_features->>'Gender') end
));
$function$
