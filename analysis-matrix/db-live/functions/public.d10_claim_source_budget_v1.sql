-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer, p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_claim_source_budget_v1(p_limit integer, p_job_id uuid)
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE v_rows jsonb;
BEGIN
 SELECT coalesce(jsonb_agg(to_jsonb(t)),'[]'::jsonb) INTO v_rows
 FROM public.claim_next_source_checks(least(greatest(p_limit,1),20),p_job_id) t;
 RETURN QUERY SELECT t.value||jsonb_build_object('claimed_at',c.updated_at)
 FROM jsonb_array_elements(v_rows) t JOIN public.lexeme_source_checks c ON c.id=(t.value->>'id')::uuid;
END $function$
