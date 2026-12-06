-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_lexeme_id uuid, p_result jsonb
CREATE OR REPLACE FUNCTION public.d10_mark_naob_split_done_v1(p_job_id uuid, p_lexeme_id uuid, p_result jsonb)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  INSERT INTO private.d10_job_naob_split_v1 (job_id, lexeme_id, result)
  VALUES (p_job_id, p_lexeme_id, coalesce(p_result, '{}'::jsonb))
  ON CONFLICT (job_id, lexeme_id) DO UPDATE SET result = excluded.result, done_at = now();
$function$
