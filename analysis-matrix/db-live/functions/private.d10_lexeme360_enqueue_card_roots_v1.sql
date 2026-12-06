-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_lexeme360_enqueue_card_roots_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
  PERFORM private.lexeme360_enqueue_v1(
    ARRAY(SELECT DISTINCT b.root_lexeme_id
          FROM public.expression_catalog e
          JOIN private.lexeme360_expression_roots_v1 b ON b.expression_id = e.id
          WHERE e.lexeme_id = NEW.id),
    'expression_card_learning_or_status_v7');
  RETURN NULL;
END $function$
