-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pair_id uuid, p_lease_token uuid, p_error text
CREATE OR REPLACE FUNCTION public.d10_synonym_release_pair_v1(p_pair_id uuid, p_lease_token uuid, p_error text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_max integer;
  v_status text;
BEGIN
  SELECT max_attempts INTO v_max FROM public.synonym_verifier_config_v1 WHERE singleton;
  UPDATE public.synonym_pair_v1
  SET status = CASE WHEN attempts >= coalesce(v_max, 3) THEN 'failed' ELSE 'retry_wait' END,
      next_attempt_at = now() + make_interval(mins => 10 * attempts),
      last_error = left(coalesce(p_error, 'unknown'), 500),
      lease_token = NULL, lease_until = NULL, updated_at = now()
  WHERE id = p_pair_id AND status = 'processing' AND lease_token = p_lease_token
  RETURNING status INTO v_status;
  RETURN jsonb_build_object('ok', true, 'status', v_status);
END
$function$
