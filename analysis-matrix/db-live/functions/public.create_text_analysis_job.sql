-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text, p_user_id text
CREATE OR REPLACE FUNCTION public.create_text_analysis_job(p_text text, p_user_id text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  return public.create_text_analysis_job_v2(p_text, p_user_id);
end;
$function$
