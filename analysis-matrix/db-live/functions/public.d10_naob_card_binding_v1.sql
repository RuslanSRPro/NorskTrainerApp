-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.d10_naob_card_binding_v1(p_lexeme_id uuid)
 RETURNS TABLE(slug text, definition text, main_lexeme_id uuid, decision text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT c.slug, c.definition, c.main_lexeme_id, c.decision
  FROM private.d10_naob_homograph_cards_v1 c
  WHERE c.card_lexeme_id = p_lexeme_id AND c.decision IN ('main_article', 'r9_card')
  LIMIT 1;
$function$
