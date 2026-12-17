-- C-1217-14 (17.12.2026, acceptance list of the user): one handler per check, a paid verdict is never lost, at most two high
-- reviews for the whole project. Apply BEFORE the functions are deployed; the functions running now do not use these objects.
--   1. private.d10_ai_lease_v1 + acquire / keep / release: leases with a token and a limited term
--   2. d10_ai_review_continuation_interim_v1: a paid refusal that is judged once more
--   3. the continuation path 'example': a new example judged alone
--   4. the wait kind 'slot' (never counted)
-- No card, translation or example is changed.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS private.d10_ai_lease_v1 (
  lease_key text PRIMARY KEY,
  token uuid NOT NULL,
  leased_until timestamptz NOT NULL,
  acquired_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE private.d10_ai_lease_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.d10_ai_lease_v1 FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.d10_ai_lease_acquire_v1(p_kind text, p_key text, p_token uuid, p_ttl_s integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_keys text[]; v_key text; v_got text; v_until timestamptz;
BEGIN
  IF p_token IS NULL OR p_ttl_s IS NULL OR p_ttl_s NOT BETWEEN 1 AND 600 THEN RAISE EXCEPTION 'AI_LEASE_INVALID'; END IF;
  -- the limit of the project lives here, not in the code of one call
  IF p_kind = 'high_review' THEN v_keys := ARRAY['high_review:1', 'high_review:2'];
  ELSIF p_kind = 'work' AND coalesce(btrim(p_key), '') <> '' THEN v_keys := ARRAY['work:' || p_key];
  ELSE RAISE EXCEPTION 'AI_LEASE_KIND_UNKNOWN: %', p_kind; END IF;
  FOREACH v_key IN ARRAY v_keys LOOP
    INSERT INTO private.d10_ai_lease_v1 AS l (lease_key, token, leased_until, acquired_at)
    VALUES (v_key, p_token, clock_timestamp() + make_interval(secs => p_ttl_s), clock_timestamp())
    ON CONFLICT (lease_key) DO UPDATE SET token = excluded.token, leased_until = excluded.leased_until, acquired_at = excluded.acquired_at
      WHERE l.leased_until <= clock_timestamp()
    RETURNING l.lease_key INTO v_got;
    IF v_got IS NOT NULL THEN RETURN jsonb_build_object('acquired', true, 'key', v_got); END IF;
  END LOOP;
  SELECT min(leased_until) INTO v_until FROM private.d10_ai_lease_v1 WHERE lease_key = ANY (v_keys);
  RETURN jsonb_build_object('acquired', false,
    'retry_after_s', greatest(1, ceil(extract(epoch FROM coalesce(v_until, clock_timestamp()) - clock_timestamp()))::integer));
END $fn$;

CREATE OR REPLACE FUNCTION public.d10_ai_lease_keep_v1(p_key text, p_token uuid, p_ttl_s integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF p_token IS NULL OR p_ttl_s IS NULL OR p_ttl_s NOT BETWEEN 1 AND 600 THEN RAISE EXCEPTION 'AI_LEASE_INVALID'; END IF;
  UPDATE private.d10_ai_lease_v1 SET leased_until = clock_timestamp() + make_interval(secs => p_ttl_s)
   WHERE lease_key = p_key AND token = p_token;
  RETURN FOUND;
END $fn$;

CREATE OR REPLACE FUNCTION public.d10_ai_lease_release_v1(p_key text, p_token uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  DELETE FROM private.d10_ai_lease_v1 WHERE lease_key = p_key AND token = p_token;
  RETURN FOUND;
END $fn$;

CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_interim_v1(p_id uuid, p_token uuid, p_evidence jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  IF jsonb_typeof(p_evidence -> 'interim_refusal') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'CONTINUATION_INTERIM_INVALID'; END IF;
  UPDATE private.d10_ai_review_continuation_v1 SET review_evidence = p_evidence, updated_at = now()
   WHERE id = p_id AND status = 'open' AND claim_token = p_token AND claimed_until > now();
  RETURN FOUND;
END $fn$;

REVOKE ALL ON FUNCTION public.d10_ai_lease_acquire_v1(text, text, uuid, integer), public.d10_ai_lease_keep_v1(text, uuid, integer),
  public.d10_ai_lease_release_v1(text, uuid), public.d10_ai_review_continuation_interim_v1(uuid, uuid, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_lease_acquire_v1(text, text, uuid, integer), public.d10_ai_lease_keep_v1(text, uuid, integer),
  public.d10_ai_lease_release_v1(text, uuid), public.d10_ai_review_continuation_interim_v1(uuid, uuid, jsonb) TO service_role;

ALTER TABLE private.d10_ai_review_continuation_v1 DROP CONSTRAINT d10_ai_review_continuation_v1_path_check;
ALTER TABLE private.d10_ai_review_continuation_v1 ADD CONSTRAINT d10_ai_review_continuation_v1_path_check
  CHECK (path = ANY (ARRAY['generation'::text, 'g7'::text, 'example'::text]));

-- only the list of kinds changes; the rest of the function stays exactly as it is in the database
DO $do$
DECLARE v_def text := pg_get_functiondef('public.d10_record_enrichment_wait_v1(uuid,text,uuid,text,boolean,integer,integer,text)'::regprocedure);
  v_old constant text := $q$p_kind NOT IN ('budget', 'next_call', 'claimed', 'timeout')$q$;
  v_new constant text := $q$p_kind NOT IN ('slot', 'budget', 'next_call', 'claimed', 'timeout')$q$;
BEGIN
  IF position(v_new IN v_def) > 0 THEN RETURN; END IF;
  IF (length(v_def) - length(replace(v_def, v_old, ''))) <> length(v_old) THEN RAISE EXCEPTION 'C1217_14_ANCHOR: d10_record_enrichment_wait_v1'; END IF;
  EXECUTE replace(v_def, v_old, v_new);
END $do$;

DO $do$
DECLARE a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); c uuid := gen_random_uuid(); k1 text; k2 text; r jsonb;
BEGIN
  -- self-check on a key of its own; nothing stays
  r := public.d10_ai_lease_acquire_v1('work', 'c1217-14-check', a, 30); k1 := r ->> 'key';
  IF (r ->> 'acquired')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'C1217_14_CHECK: first'; END IF;
  IF (public.d10_ai_lease_acquire_v1('work', 'c1217-14-check', b, 30) ->> 'acquired')::boolean THEN RAISE EXCEPTION 'C1217_14_CHECK: second'; END IF;
  UPDATE private.d10_ai_lease_v1 SET leased_until = clock_timestamp() - interval '1 second' WHERE lease_key = k1;
  IF NOT (public.d10_ai_lease_acquire_v1('work', 'c1217-14-check', b, 30) ->> 'acquired')::boolean THEN RAISE EXCEPTION 'C1217_14_CHECK: expired'; END IF;
  IF public.d10_ai_lease_release_v1(k1, a) OR public.d10_ai_lease_keep_v1(k1, a, 30) THEN RAISE EXCEPTION 'C1217_14_CHECK: late'; END IF;
  IF NOT public.d10_ai_lease_release_v1(k1, b) THEN RAISE EXCEPTION 'C1217_14_CHECK: release'; END IF;
END $do$;
COMMIT;
