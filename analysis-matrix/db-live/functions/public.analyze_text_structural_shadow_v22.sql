-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_v22(p_text text, p_release_code text DEFAULT 'runtime-structural-v1.22'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare d jsonb;
begin
 d:=public.analyze_text_structural_shadow_v21(p_text,p_release_code);
 d:=public.apply_subordinate_clause_foundation_v1(d);
 return d;
end;
$function$
