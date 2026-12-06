-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_reverify_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_version text := public.d10_synonym_verifier_version_v1();
  v_n integer;
BEGIN
  UPDATE public.synonym_pair_v1
  SET status = 'queued',
      history = history || jsonb_build_array(jsonb_build_object('decision', decision, 'confidence', confidence,
        'verifier_version', verifier_version, 'verified_at', verified_at, 'reason', verification_evidence->>'reason',
        'superseded_at', now(), 'why', 'reverify_' || v_version)),
      decision = NULL, confidence = NULL, verification_evidence = '{}'::jsonb, verifier_version = NULL,
      verified_at = NULL, attempts = 0, next_attempt_at = NULL, last_error = NULL,
      lease_token = NULL, lease_until = NULL, updated_at = now()
  WHERE status IN ('done', 'failed') AND published = false
    AND verifier_version LIKE 'ai:%' AND verifier_version <> v_version;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'requeued', v_n, 'verifier_version', v_version);
END
$function$
