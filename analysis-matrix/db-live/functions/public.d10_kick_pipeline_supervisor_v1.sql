-- live definition (pg_get_functiondef), overloads: 1

-- args: p_depth integer
CREATE OR REPLACE FUNCTION public.d10_kick_pipeline_supervisor_v1(p_depth integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  k text;
BEGIN
  IF p_depth IS NULL OR p_depth < 1 OR p_depth > 100 THEN
    RAISE EXCEPTION 'INVALID_SUPERVISOR_KICK_DEPTH';
  END IF;

  SELECT decrypted_secret INTO k
  FROM vault.decrypted_secrets
  WHERE name = 'service_role_key';

  PERFORM net.http_post(
    url := 'https://kevpkawrbtovrgyjkkvu.supabase.co/functions/v1/pipeline-supervisor',
    headers := jsonb_build_object(
      'apikey', k,
      'Authorization', 'Bearer ' || k,
      'Content-Type', 'application/json'
    ),
    body := jsonb_build_object('kick_depth', p_depth),
    timeout_milliseconds := 120000
  );
END;
$function$
