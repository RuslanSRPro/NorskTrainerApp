-- live definition (pg_get_functiondef), overloads: 1

-- args: p_attempt_count integer
CREATE OR REPLACE FUNCTION public.get_retry_delay(p_attempt_count integer)
 RETURNS interval
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case
    when p_attempt_count <= 1 then interval '1 minute'
    when p_attempt_count = 2 then interval '5 minutes'
    when p_attempt_count = 3 then interval '30 minutes'
    else interval '2 hours'
  end;
$function$
