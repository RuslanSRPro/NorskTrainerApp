-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_main_sense_ai_pending_v1()
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'private'
AS $function$
  SELECT CASE WHEN (SELECT enabled FROM private.d10_main_sense_ai_config_v1) THEN
    (SELECT count(*)::integer FROM private.d10_main_sense_ai_queue_v1
     WHERE (status = 'pending' OR (status = 'leased' AND lease_until < now())) AND attempts < 3) ELSE 0 END
$function$
