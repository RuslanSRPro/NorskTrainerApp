-- live definition (pg_get_functiondef), overloads: 1

-- args: p_check_id uuid, p_claimed_at timestamp with time zone, p_responses jsonb
CREATE OR REPLACE FUNCTION public.d10_source_budget_http_put_v1(p_check_id uuid, p_claimed_at timestamp with time zone, p_responses jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
 IF jsonb_typeof(p_responses)<>'array' OR jsonb_array_length(p_responses)>20 OR octet_length(p_responses::text)>12000000 THEN RAISE EXCEPTION 'invalid source HTTP checkpoint'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_responses) r WHERE coalesce(r->>'url','')!~'^https://([a-z0-9-]+\\.)?naob\\.no/' OR coalesce(r->>'status','')!~'^(2[0-9][0-9]|404)$') THEN RAISE EXCEPTION 'foreign source in checkpoint'; END IF;
 PERFORM 1 FROM public.lexeme_source_checks WHERE id=p_check_id AND source='NAOB' AND status='processing' AND updated_at=p_claimed_at FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'stale source HTTP checkpoint claim'; END IF;
 INSERT INTO private.d10_source_budget_http_v1(check_id,responses) VALUES(p_check_id,p_responses)
 ON CONFLICT(check_id) DO UPDATE SET responses=excluded.responses,updated_at=clock_timestamp();
END $function$
