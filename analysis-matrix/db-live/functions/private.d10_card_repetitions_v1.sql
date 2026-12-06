-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_card_repetitions_v1(p_id uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT coalesce(sum(coalesce(p.repetitions, 0)), 0)::integer FROM public.learning_progress p WHERE p.lexeme_id = p_id
$function$
