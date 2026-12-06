-- live definition (pg_get_functiondef), overloads: 1

-- args: p_check_id uuid
CREATE OR REPLACE FUNCTION public.d10_source_budget_http_get_v1(p_check_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT coalesce((SELECT h.responses FROM private.d10_source_budget_http_v1 h
 JOIN public.lexeme_source_checks c ON c.id=h.check_id
 JOIN public.lexeme_processing_jobs j ON j.id=c.job_id
 WHERE h.check_id=p_check_id AND c.source='NAOB'
 AND h.updated_at>=j.created_at AND h.updated_at>clock_timestamp()-interval '24 hours'),'[]'::jsonb);
$function$
