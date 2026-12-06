-- live definition (pg_get_functiondef), overloads: 1

-- args: p_morph jsonb
CREATE OR REPLACE FUNCTION public.phrase_build_has_nonfinite_verb_hypothesis_v1(p_morph jsonb)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select exists(
  select 1
  from jsonb_array_elements(coalesce(p_morph->'surviving_readings','[]'::jsonb)) r
  where r->>'source_pos'='verb'
    and r#>>'{features,VerbForm}' in ('Inf','Part')
);
$function$
