-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_fit_pending_v1()
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'private'
AS $function$ SELECT count(*)::integer FROM private.synonym_sense_fit_v1 WHERE status IN ('queued','processing'); $function$
