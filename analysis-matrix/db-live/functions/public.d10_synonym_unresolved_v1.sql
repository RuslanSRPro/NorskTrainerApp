-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer
CREATE OR REPLACE FUNCTION public.d10_synonym_unresolved_v1(p_limit integer DEFAULT 300)
 RETURNS TABLE(target_text text, target_kind text, reason text, root_lemmas text[], naob_glosses text[], candidate_ids uuid[], child_job_id uuid, updated_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT * FROM public.d10_synonym_unresolved_v2(p_limit,0)
$function$
