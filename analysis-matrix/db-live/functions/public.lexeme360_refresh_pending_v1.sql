-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.lexeme360_refresh_pending_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_lexeme360_queue_v1 (02.11.2026): queue state, read only.
  SELECT jsonb_build_object(
    'pending', count(DISTINCT q.lexeme_id),
    'queue_rows', count(*),
    'oldest_age_s', round(extract(epoch FROM clock_timestamp() - min(q.requested_at))::numeric, 1))
  FROM private.lexeme360_refresh_queue_v1 q;
$function$
