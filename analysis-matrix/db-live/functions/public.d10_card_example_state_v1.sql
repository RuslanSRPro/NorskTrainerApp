-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_card_example_state_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, sense_class text, translated boolean, display_priority integer, basis_value text, basis_sense_ref text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT c.lexeme_id, c.id, c.sense_class, c.translated, c.display_priority, c.basis_value, c.basis_sense_ref
  FROM private.d10_card_example_candidates_v1(p_lexeme_ids[1:200]) c
$function$
