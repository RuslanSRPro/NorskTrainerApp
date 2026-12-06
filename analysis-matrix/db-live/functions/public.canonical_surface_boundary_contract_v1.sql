-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.canonical_surface_boundary_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
  select contract
  from public.grammar_language_contract_registry_v1
  where contract_code = 'canonical-surface-boundary-v1';
$function$
