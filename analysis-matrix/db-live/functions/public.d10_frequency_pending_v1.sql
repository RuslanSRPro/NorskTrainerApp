-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_frequency_pending_v1()
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'private'
AS $function$
  SELECT count(*)::integer FROM private.d10_frequency_queue_v1
  WHERE status = 'pending' OR (status = 'leased' AND lease_until < now())
$function$
