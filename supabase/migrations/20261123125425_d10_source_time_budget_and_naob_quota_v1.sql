-- Shared NAOB rolling-window quota; no card/source-evidence changes.
CREATE TABLE IF NOT EXISTS private.d10_naob_quota_v1 (
  singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
  requests timestamptz[] NOT NULL DEFAULT '{}', blocked_until timestamptz
);
ALTER TABLE private.d10_naob_quota_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_naob_quota_v1 FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.d10_naob_request_slot_v1(p_cooldown_seconds integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public AS $fn$
DECLARE v_now timestamptz; v_times timestamptz[]; v_block timestamptz; v_next timestamptz;
BEGIN
  PERFORM pg_advisory_xact_lock(11232330);
  v_now:=clock_timestamp();
  INSERT INTO private.d10_naob_quota_v1(singleton) VALUES(true) ON CONFLICT DO NOTHING;
  SELECT ARRAY(SELECT t FROM unnest(q.requests) t WHERE t>v_now-interval '60 seconds' ORDER BY t),q.blocked_until
  INTO v_times,v_block FROM private.d10_naob_quota_v1 q WHERE singleton;
  IF p_cooldown_seconds>0 THEN
    v_block:=greatest(coalesce(v_block,v_now),v_now+make_interval(secs=>least(p_cooldown_seconds,3600)));
  END IF;
  v_next:=CASE WHEN cardinality(v_times)>=30 THEN v_times[1]+interval '60 seconds' ELSE v_now END;
  v_next:=greatest(v_next,coalesce(v_block,v_now));
  IF v_next>v_now THEN
    UPDATE private.d10_naob_quota_v1 SET requests=v_times,blocked_until=v_block WHERE singleton;
    RETURN jsonb_build_object('allowed',false,'retry_at',v_next,'retry_after_ms',ceil(extract(epoch from v_next-v_now)*1000));
  END IF;
  UPDATE private.d10_naob_quota_v1 SET requests=array_append(v_times,v_now),blocked_until=NULL WHERE singleton;
  RETURN jsonb_build_object('allowed',true,'retry_after_ms',0);
END $fn$;
REVOKE ALL ON FUNCTION public.d10_naob_request_slot_v1(integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.d10_naob_request_slot_v1(integer) TO service_role;

-- Preserve the existing claim order and limits; add the exact ownership stamp.
CREATE OR REPLACE FUNCTION public.d10_claim_source_budget_v1(p_limit integer,p_job_id uuid)
RETURNS SETOF jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public AS $fn$
DECLARE v_rows jsonb;
BEGIN
 SELECT coalesce(jsonb_agg(to_jsonb(t)),'[]'::jsonb) INTO v_rows
 FROM public.claim_next_source_checks(least(greatest(p_limit,1),20),p_job_id) t;
 RETURN QUERY SELECT t.value||jsonb_build_object('claimed_at',c.updated_at)
 FROM jsonb_array_elements(v_rows) t JOIN public.lexeme_source_checks c ON c.id=(t.value->>'id')::uuid;
END $fn$;
-- The data-modifying CTE in the old claim is visible after its function returns.
CREATE OR REPLACE FUNCTION public.d10_release_source_budget_v1(p_claims jsonb,p_retry_at timestamptz DEFAULT NULL)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public AS $fn$
DECLARE v_count integer;
BEGIN
 IF jsonb_typeof(p_claims)<>'array' OR jsonb_array_length(p_claims)>20 THEN RAISE EXCEPTION 'invalid claims'; END IF;
 UPDATE public.lexeme_source_checks c
 SET status=CASE WHEN p_retry_at>clock_timestamp() THEN 'retry_scheduled' ELSE 'pending' END,
     next_retry_at=CASE WHEN p_retry_at>clock_timestamp() THEN p_retry_at ELSE NULL END,updated_at=clock_timestamp()
 FROM jsonb_to_recordset(p_claims) AS x(id uuid,claimed_at timestamptz)
 WHERE c.id=x.id AND c.status='processing' AND c.updated_at=x.claimed_at;
 GET DIAGNOSTICS v_count=ROW_COUNT; RETURN v_count;
END $fn$;
REVOKE ALL ON FUNCTION public.d10_claim_source_budget_v1(integer,uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.d10_release_source_budget_v1(jsonb,timestamptz) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.d10_claim_source_budget_v1(integer,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.d10_release_source_budget_v1(jsonb,timestamptz) TO service_role;
