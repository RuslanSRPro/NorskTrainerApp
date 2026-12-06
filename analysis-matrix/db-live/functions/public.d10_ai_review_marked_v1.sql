-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_ai_review_marked_v1(p_lexeme_ids uuid[])
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT rr.lexeme_id FROM private.d10_ai_review_rejections_v1 rr
  WHERE rr.lexeme_id = ANY(coalesce(p_lexeme_ids, '{}'::uuid[]));
$function$
