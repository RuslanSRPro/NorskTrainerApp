-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.d10_clear_ai_review_rejection_v1(p_lexeme_id uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  DELETE FROM private.d10_ai_review_rejections_v1 WHERE lexeme_id = p_lexeme_id;
$function$
