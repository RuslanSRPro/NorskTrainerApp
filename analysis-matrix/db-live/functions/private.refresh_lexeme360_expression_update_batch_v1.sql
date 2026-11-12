-- live definition (pg_get_functiondef), overloads: 

-- args: 
CREATE OR REPLACE FUNCTION private.refresh_lexeme360_expression_update_batch_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_lexeme360_queue_v1 (02.11.2026): registration only, no recompute in the writer's transaction.
-- Change detection is the same as D10_lexeme360_trigger_narrow_v2 (md5 a615f99b...): only rows whose
-- 360-relevant fields changed (id, lexeme_id, verification_status, lemma, expression_subtype,
-- ordbokene_status, ordbokene_article_id via to_jsonb, verification_evidence). The affected cards
-- (roots of the changed expressions, old and new lexeme_id, cards of all expressions of those roots)
-- are appended to private.lexeme360_refresh_queue_v1. public.lexeme360_refresh_drain_v1 recomputes them
-- with the unchanged calculation (private.lexeme360_calc_v1), locking lexemes in id order with SKIP LOCKED.
DECLARE
  v_changed_ids uuid[];
  v_changed_lexeme_ids uuid[];
BEGIN
  SELECT
    coalesce(array_agg(DISTINCT x.id) FILTER (WHERE x.id IS NOT NULL), '{}'::uuid[]),
    coalesce(array_agg(DISTINCT x.lexeme_id) FILTER (WHERE x.lexeme_id IS NOT NULL), '{}'::uuid[])
  INTO v_changed_ids, v_changed_lexeme_ids
  FROM old_expression_rows o
  FULL JOIN new_expression_rows n ON n.id = o.id
  CROSS JOIN LATERAL (VALUES (o.id, o.lexeme_id), (n.id, n.lexeme_id)) AS x(id, lexeme_id)
  WHERE o.id IS NULL
     OR n.id IS NULL
     OR jsonb_build_array(to_jsonb(o) -> 'lexeme_id', to_jsonb(o) -> 'verification_status',
                          to_jsonb(o) -> 'lemma', to_jsonb(o) -> 'expression_subtype',
                          to_jsonb(o) -> 'ordbokene_status', to_jsonb(o) -> 'ordbokene_article_id',
                          to_jsonb(o) -> 'verification_evidence')
        IS DISTINCT FROM
        jsonb_build_array(to_jsonb(n) -> 'lexeme_id', to_jsonb(n) -> 'verification_status',
                          to_jsonb(n) -> 'lemma', to_jsonb(n) -> 'expression_subtype',
                          to_jsonb(n) -> 'ordbokene_status', to_jsonb(n) -> 'ordbokene_article_id',
                          to_jsonb(n) -> 'verification_evidence');

  IF cardinality(v_changed_ids) = 0 THEN
    RETURN NULL;
  END IF;

  PERFORM private.lexeme360_enqueue_v1(ARRAY(
    WITH affected_roots AS (
      SELECT DISTINCT binding.root_lexeme_id
      FROM private.lexeme360_expression_roots_v1 binding
      WHERE binding.expression_id = ANY(v_changed_ids)
    )
    SELECT root_lexeme_id FROM affected_roots
    UNION
    SELECT unnest(v_changed_lexeme_ids)
    UNION
    SELECT expression.lexeme_id
    FROM affected_roots root
    JOIN private.lexeme360_expression_roots_v1 binding
      ON binding.root_lexeme_id = root.root_lexeme_id
    JOIN public.expression_catalog expression
      ON expression.id = binding.expression_id
    WHERE expression.lexeme_id IS NOT NULL
  ), 'expression_update');

  RETURN NULL;
END;
$function$
