-- live definition (pg_get_functiondef), overloads: 1

-- args: p_morph jsonb
CREATE OR REPLACE FUNCTION public.phrase_build_selected_nonfinite_v1(p_morph jsonb)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select coalesce(p_morph#>>'{selected_reading,source_pos}','')='verb'
   and coalesce(p_morph#>>'{selected_reading,features,VerbForm}','') in ('Inf','Part');
$function$
