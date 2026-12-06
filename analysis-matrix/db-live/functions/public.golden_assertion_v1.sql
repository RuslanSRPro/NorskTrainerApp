-- live definition (pg_get_functiondef), overloads: 1

-- args: p_code text, p_pass boolean, p_actual jsonb
CREATE OR REPLACE FUNCTION public.golden_assertion_v1(p_code text, p_pass boolean, p_actual jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object('code',p_code,'passed',coalesce(p_pass,false),'actual',coalesce(p_actual,'{}'::jsonb));
$function$
