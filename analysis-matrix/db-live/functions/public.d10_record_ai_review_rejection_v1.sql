-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_reason text, p_detail jsonb, p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_record_ai_review_rejection_v1(p_lexeme_id uuid, p_reason text, p_detail jsonb DEFAULT '{}'::jsonb, p_job_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  INSERT INTO private.d10_ai_review_rejections_v1 (lexeme_id, job_id, reason, detail, recorded_at)
  VALUES (p_lexeme_id, p_job_id, p_reason, coalesce(p_detail, '{}'::jsonb), now())
  ON CONFLICT (lexeme_id) DO UPDATE SET job_id = excluded.job_id, reason = excluded.reason,
    detail = excluded.detail, recorded_at = excluded.recorded_at;
$function$
