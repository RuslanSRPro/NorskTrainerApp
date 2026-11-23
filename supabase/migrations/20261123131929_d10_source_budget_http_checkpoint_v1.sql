-- Only responses from an interrupted NAOB check; never a prior audit's verdict.
CREATE TABLE IF NOT EXISTS private.d10_source_budget_http_v1(
 check_id uuid PRIMARY KEY REFERENCES public.lexeme_source_checks(id) ON DELETE CASCADE,
 responses jsonb NOT NULL, updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE private.d10_source_budget_http_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_source_budget_http_v1 FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.d10_source_budget_http_get_v1(p_check_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public AS $fn$
 SELECT coalesce((SELECT h.responses FROM private.d10_source_budget_http_v1 h
 JOIN public.lexeme_source_checks c ON c.id=h.check_id
 JOIN public.lexeme_processing_jobs j ON j.id=c.job_id
 WHERE h.check_id=p_check_id AND c.source='NAOB'
 AND h.updated_at>=j.created_at AND h.updated_at>clock_timestamp()-interval '24 hours'),'[]'::jsonb);
$fn$;
CREATE OR REPLACE FUNCTION public.d10_source_budget_http_put_v1(p_check_id uuid,p_claimed_at timestamptz,p_responses jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public AS $fn$
BEGIN
 IF jsonb_typeof(p_responses)<>'array' OR jsonb_array_length(p_responses)>20 OR octet_length(p_responses::text)>12000000 THEN RAISE EXCEPTION 'invalid source HTTP checkpoint'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_responses) r WHERE coalesce(r->>'url','')!~'^https://([a-z0-9-]+\.)?naob\.no/' OR coalesce(r->>'status','')!~'^(2[0-9][0-9]|404)$') THEN RAISE EXCEPTION 'foreign source in checkpoint'; END IF;
 PERFORM 1 FROM public.lexeme_source_checks WHERE id=p_check_id AND source='NAOB' AND status='processing' AND updated_at=p_claimed_at FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'stale source HTTP checkpoint claim'; END IF;
 INSERT INTO private.d10_source_budget_http_v1(check_id,responses) VALUES(p_check_id,p_responses)
 ON CONFLICT(check_id) DO UPDATE SET responses=excluded.responses,updated_at=clock_timestamp();
END $fn$;
REVOKE ALL ON FUNCTION public.d10_source_budget_http_get_v1(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.d10_source_budget_http_put_v1(uuid,timestamptz,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.d10_source_budget_http_get_v1(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.d10_source_budget_http_put_v1(uuid,timestamptz,jsonb) TO service_role;
