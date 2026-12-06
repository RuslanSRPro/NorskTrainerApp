-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_problem_cards_count_v3()
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
 SELECT count(*)::integer FROM private.d10_problem_cards_cache_v1 c WHERE private.d10_problem_card_is_old_v1(c)
$function$
