-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_release_code text
CREATE OR REPLACE FUNCTION public.analyze_text_structural_shadow_v19(p_text text, p_release_code text DEFAULT 'runtime-structural-v1.19'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$ declare v_doc jsonb; begin v_doc:=public.analyze_text_structural_shadow_v18(p_text,p_release_code); v_doc:=public.apply_representative_rule_suite_v1(v_doc,'representative-rule-suite-v1'); return v_doc; end; $function$
