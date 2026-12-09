-- C-1207-18 (decided 09.12.2026): before a kept (reviewed) continuation is published, the writer proves it still owns it
-- and that the basis is the one that was reviewed; a changed basis makes the old continuation inapplicable.
--  * confirm: the row is 'reviewed', the claim is OURS and not expired, the stored basis (context_sha) equals the basis the
--    writer is publishing on; the claim is extended (so the write cannot outlive it unnoticed). Any other case -> false,
--    nothing is written by the caller.
--  * supersede_stale: open/reviewed rows of the same card, path, missing fields, rules version and reviewer, but of an
--    OLDER basis (other context_sha), that nobody holds now, are closed as 'superseded' (never published later).
CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_confirm_v1(p_id uuid, p_token uuid, p_context_sha text, p_ttl_s integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
BEGIN
  UPDATE private.d10_ai_review_continuation_v1
     SET claimed_until = now() + make_interval(secs => greatest(coalesce(p_ttl_s, 120), 30)), updated_at = now()
   WHERE id = p_id AND status = 'reviewed' AND claim_token = p_token AND claimed_until > now()
     AND context_sha = p_context_sha;
  RETURN FOUND;
END $fn$;

CREATE OR REPLACE FUNCTION public.d10_ai_review_continuation_supersede_stale_v1(
  p_job_id uuid, p_entity_kind text, p_entity_id uuid, p_path text, p_missing text[], p_policy text, p_reviewer jsonb,
  p_context_sha text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private' AS $fn$
DECLARE v_n integer;
BEGIN
  UPDATE private.d10_ai_review_continuation_v1
     SET status = 'superseded', close_note = 'the basis changed', claim_token = NULL, claimed_until = NULL, updated_at = now()
   WHERE job_id = p_job_id AND entity_kind = p_entity_kind AND entity_id = p_entity_id AND path = p_path
     AND missing = (SELECT array_agg(x ORDER BY x) FROM unnest(p_missing) x)
     AND policy_version = p_policy AND reviewer = p_reviewer
     AND context_sha <> p_context_sha AND status IN ('open', 'reviewed')
     AND (claimed_until IS NULL OR claimed_until <= now());
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $fn$;

REVOKE ALL ON FUNCTION public.d10_ai_review_continuation_confirm_v1(uuid, uuid, text, integer),
  public.d10_ai_review_continuation_supersede_stale_v1(uuid, text, uuid, text, text[], text, jsonb, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_ai_review_continuation_confirm_v1(uuid, uuid, text, integer),
  public.d10_ai_review_continuation_supersede_stale_v1(uuid, text, uuid, text, text[], text, jsonb, text) TO service_role;
