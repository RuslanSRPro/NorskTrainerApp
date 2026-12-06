-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pattern_type text, p_manifest jsonb
CREATE OR REPLACE FUNCTION public.runtime_compiler_rule_type_v2(p_pattern_type text, p_manifest jsonb)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select case when p_pattern_type='morphological_inflection' then 'morphology'
            else public.runtime_compiler_rule_type_v1(p_pattern_type,p_manifest) end;
$function$
