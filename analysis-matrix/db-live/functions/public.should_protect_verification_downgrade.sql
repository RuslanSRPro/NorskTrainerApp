-- live definition (pg_get_functiondef), overloads: 1

-- args: p_old_quality text, p_new_quality text, p_old_found boolean, p_new_found boolean
CREATE OR REPLACE FUNCTION public.should_protect_verification_downgrade(p_old_quality text, p_new_quality text, p_old_found boolean, p_new_found boolean)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select false;
$function$
