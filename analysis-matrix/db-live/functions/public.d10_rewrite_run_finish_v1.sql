-- live definition (pg_get_functiondef), overloads: 1

-- args: p_run_id uuid
CREATE OR REPLACE FUNCTION public.d10_rewrite_run_finish_v1(p_run_id uuid)
 RETURNS timestamp with time zone
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  UPDATE private.d10_rewrite_run_v1 SET finished_at = coalesce(finished_at, now()) WHERE id = p_run_id RETURNING finished_at
$function$
