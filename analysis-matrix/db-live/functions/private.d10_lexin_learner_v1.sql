-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION private.d10_lexin_learner_v1(p_lexeme_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT coalesce((SELECT v.rating -> 'sources' ->> 'lexin' = 'learner_entry'
                   FROM public.verification_stars_v1 v WHERE v.entity_id = p_lexeme_id LIMIT 1), false)
$function$
