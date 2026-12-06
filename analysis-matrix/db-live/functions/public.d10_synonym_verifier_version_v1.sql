-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_verifier_version_v1()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 -- D10_synonym_v12_v1: contract v12 = relation check v11b + rules_v12 (model and thinking level in the version)
 -- D10_synonym_r13_v1: rules r13 (prompt v11c + rules_v13 + second answer) adds ':r13'; rules r12 keeps the version
 SELECT CASE WHEN verifier_contract = 'v12' THEN 'ai:synonym_pair_v12:'||model||'@'||coalesce(verifier_thinking, 'default')
     ||CASE WHEN verifier_rules = 'r13' THEN ':r13' ELSE '' END
   ELSE 'ai:synonym_pair_v10:'||model END FROM public.synonym_verifier_config_v1 WHERE singleton
$function$
