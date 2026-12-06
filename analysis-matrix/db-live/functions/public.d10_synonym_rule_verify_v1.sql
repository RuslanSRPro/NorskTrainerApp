-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.d10_synonym_rule_verify_v1(p_limit integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT jsonb_build_object('ok',true,'verified_by_rule',0,'reason','mutual_reference_is_evidence_only')
$function$
