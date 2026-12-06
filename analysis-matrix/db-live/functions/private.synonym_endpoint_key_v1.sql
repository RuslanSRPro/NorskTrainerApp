-- live definition (pg_get_functiondef), overloads: 1

-- args: t text, i uuid, a bigint, s text
CREATE OR REPLACE FUNCTION private.synonym_endpoint_key_v1(t text, i uuid, a bigint, s text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT jsonb_build_array(t,i,a,coalesce(
  (SELECT 'path:'||p.sense_path FROM public.d10_synonym_sense_path_v1(a,s) p
   WHERE nullif(p.sense_path,'') IS NOT NULL LIMIT 1),
  'text:'||lower(btrim(regexp_replace(coalesce(s,''),'\\s+',' ','g')))))::text
$function$
