-- live definition (pg_get_functiondef), overloads: 1

-- args: p_old_status text, p_old_confidence text, p_new_status text, p_new_confidence text
CREATE OR REPLACE FUNCTION public.should_protect_semantic_downgrade(p_old_status text, p_old_confidence text, p_new_status text, p_new_confidence text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select false;
$function$
