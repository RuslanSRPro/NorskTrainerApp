-- live definition (pg_get_functiondef), overloads: 1

-- args: p_root_ids uuid[], p_expression_ids uuid[]
CREATE OR REPLACE FUNCTION private.refresh_lexeme360_binding_set_v1(p_root_ids uuid[], p_expression_ids uuid[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_lexeme360_queue_v1 (02.11.2026): registration only. Callers (binding insert/update/delete
-- triggers and bind_lexeme360_expression_roots_batch_v1) keep calling this function; the affected cards
-- are computed exactly as before and appended to private.lexeme360_refresh_queue_v1.
BEGIN
  IF coalesce(cardinality(p_root_ids), 0) = 0
     AND coalesce(cardinality(p_expression_ids), 0) = 0 THEN
    RETURN;
  END IF;

  PERFORM private.lexeme360_enqueue_v1(ARRAY(
    WITH changed_roots AS MATERIALIZED (
      SELECT DISTINCT root_lexeme_id AS id
      FROM unnest(p_root_ids) AS roots(root_lexeme_id)
      WHERE root_lexeme_id IS NOT NULL
    ),
    changed_expressions AS MATERIALIZED (
      SELECT DISTINCT expression_id AS id
      FROM unnest(p_expression_ids) AS expressions(expression_id)
      WHERE expression_id IS NOT NULL
    )
    SELECT id FROM changed_roots
    UNION
    SELECT expression.lexeme_id
    FROM changed_roots root
    JOIN private.lexeme360_expression_roots_v1 binding
      ON binding.root_lexeme_id = root.id
    JOIN public.expression_catalog expression
      ON expression.id = binding.expression_id
    WHERE expression.lexeme_id IS NOT NULL
    UNION
    SELECT expression.lexeme_id
    FROM changed_expressions changed
    JOIN public.expression_catalog expression ON expression.id = changed.id
    WHERE expression.lexeme_id IS NOT NULL
  ), 'binding_set');
END;
$function$
