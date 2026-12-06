-- live definition (pg_get_functiondef), overloads: 1

-- args: p_manifest_code text
CREATE OR REPLACE FUNCTION public.runtime_compiler_base_code_v1(p_manifest_code text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select 'nrg_rt_v1.'||case when left(p_manifest_code,3)='ir.' then substr(p_manifest_code,4) else p_manifest_code end;
$function$
