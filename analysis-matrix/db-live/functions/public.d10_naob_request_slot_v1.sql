-- live definition (pg_get_functiondef), overloads: 1

-- args: p_cooldown_seconds integer
CREATE OR REPLACE FUNCTION public.d10_naob_request_slot_v1(p_cooldown_seconds integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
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
END $function$
