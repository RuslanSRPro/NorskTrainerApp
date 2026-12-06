-- live definition (pg_get_functiondef), overloads: 1

-- args: p_doc jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.augment_runtime_document_with_offline_diagnostics_v1(p_doc jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare d jsonb:=p_doc;
begin
 d:=public.apply_rule_execution_pilot_v1(d,p_release_code);
 d:=public.apply_representative_rule_suite_v1(d,'representative-rule-suite-v1');
 d:=public.apply_compiler_execution_closure_v2(d,p_release_code);
 return d;
end;
$function$
