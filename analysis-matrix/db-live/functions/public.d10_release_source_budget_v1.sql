-- live definition (pg_get_functiondef), overloads: 1

-- args: p_claims jsonb, p_retry_at timestamp with time zone
CREATE OR REPLACE FUNCTION public.d10_release_source_budget_v1(p_claims jsonb, p_retry_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE v_count integer;
BEGIN
 IF jsonb_typeof(p_claims)<>'array' OR jsonb_array_length(p_claims)>20 THEN RAISE EXCEPTION 'invalid claims'; END IF;
 UPDATE public.lexeme_source_checks c
 SET status=CASE WHEN p_retry_at>clock_timestamp() THEN 'retry_scheduled' ELSE 'pending' END,
     next_retry_at=CASE WHEN p_retry_at>clock_timestamp() THEN p_retry_at ELSE NULL END,updated_at=clock_timestamp()
 FROM jsonb_to_recordset(p_claims) AS x(id uuid,claimed_at timestamptz)
 WHERE c.id=x.id AND c.status='processing' AND c.updated_at=x.claimed_at;
 GET DIAGNOSTICS v_count=ROW_COUNT; RETURN v_count;
END $function$
