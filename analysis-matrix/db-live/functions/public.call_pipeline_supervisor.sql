-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.call_pipeline_supervisor()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  k text;
begin
  select decrypted_secret into k
  from vault.decrypted_secrets
  where name = 'service_role_key';

  perform net.http_post(
    url := 'https://kevpkawrbtovrgyjkkvu.supabase.co/functions/v1/pipeline-supervisor',
    headers := jsonb_build_object(
      'apikey', k,
      'Authorization', 'Bearer ' || k,
      'Content-Type', 'application/json'
    ),
    body := '{}'::jsonb,
    -- D10 27.10.2026: 30000 -> 120000 (a tick makes several steps now)
    timeout_milliseconds := 120000
  );
end;
$function$
