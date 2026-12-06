-- live definition (pg_get_functiondef), overloads: 1

-- args: p_function text, p_body jsonb
CREATE OR REPLACE FUNCTION public.d10_synonym_bm_call_edge_v1(p_function text, p_body jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE k text;
BEGIN
  IF to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') IS NULL THEN RETURN false; END IF;
  SELECT decrypted_secret INTO k FROM vault.decrypted_secrets WHERE name = 'service_role_key';
  IF k IS NULL THEN RETURN false; END IF;
  PERFORM net.http_post(
    url := 'https://kevpkawrbtovrgyjkkvu.supabase.co/functions/v1/' || p_function,
    headers := jsonb_build_object('apikey', k, 'Authorization', 'Bearer ' || k, 'Content-Type', 'application/json'),
    body := p_body,
    timeout_milliseconds := 60000);
  RETURN true;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'd10_synonym_bm_call_edge_v1(%): %', p_function, SQLERRM;
  RETURN false;
END
$function$
