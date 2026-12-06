-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_v20(p_text text, p_release_code text DEFAULT 'runtime-structural-v1.20'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_doc jsonb;
begin
 v_doc:=public.analyze_text_structural_shadow_v19(p_text,p_release_code);
 return public.apply_compiler_execution_closure_v2(v_doc,p_release_code);
end;
$function$
