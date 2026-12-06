-- live definition (pg_get_functiondef), overloads: 1

-- args: c private.d10_problem_cards_cache_v1
CREATE OR REPLACE FUNCTION private.d10_problem_card_is_final_v1(c private.d10_problem_cards_cache_v1)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT (c.legacy OR (c.review_reason IS NOT NULL AND public.d10_problem_is_final_v1(c.review_reason, NULL)))
     AND NOT c.deferred_by_policy AND coalesce(c.synonym_status, '') NOT IN ('error', 'waiting', 'deferred')
$function$
