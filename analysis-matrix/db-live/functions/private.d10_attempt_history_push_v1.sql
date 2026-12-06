-- live definition (pg_get_functiondef), overloads: 1

-- args: p_history jsonb, p_entry jsonb
CREATE OR REPLACE FUNCTION private.d10_attempt_history_push_v1(p_history jsonb, p_entry jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  SELECT coalesce(jsonb_agg(x.e ORDER BY x.ord), '[]'::jsonb)
  FROM (
    SELECT t.e, t.ord
    FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(p_history) = 'array' THEN p_history ELSE '[]'::jsonb END
           || jsonb_build_array(p_entry)) WITH ORDINALITY AS t(e, ord)
    ORDER BY t.ord DESC
    LIMIT 5
  ) x;
$function$
