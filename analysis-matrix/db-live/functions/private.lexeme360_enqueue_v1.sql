-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[], p_reason text
CREATE OR REPLACE FUNCTION private.lexeme360_enqueue_v1(p_lexeme_ids uuid[], p_reason text)
 RETURNS integer
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_lexeme360_queue_v1 (02.11.2026): append affected cards to the queue. Append-only, no unique key,
-- so registration never waits for another transaction. Duplicates are merged by the drain.
  WITH added AS (
    INSERT INTO private.lexeme360_refresh_queue_v1 (lexeme_id, reason)
    SELECT DISTINCT x, coalesce(p_reason, 'unknown')
    FROM unnest(p_lexeme_ids) AS x
    WHERE x IS NOT NULL
    RETURNING 1
  )
  SELECT count(*)::integer FROM added;
$function$
