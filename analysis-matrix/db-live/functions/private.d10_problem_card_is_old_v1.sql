-- live definition (pg_get_functiondef), overloads: 1

-- args: c private.d10_problem_cards_cache_v1
CREATE OR REPLACE FUNCTION private.d10_problem_card_is_old_v1(c private.d10_problem_cards_cache_v1)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT c.missing_translation OR c.missing_example OR c.deferred_by_policy
      OR coalesce(c.synonym_status,'') IN ('error','waiting','deferred')
$function$
