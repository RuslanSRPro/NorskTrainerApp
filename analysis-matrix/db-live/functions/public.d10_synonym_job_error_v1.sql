-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job uuid, p_error text
CREATE OR REPLACE FUNCTION public.d10_synonym_job_error_v1(p_job uuid, p_error text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
 INSERT INTO private.synonym_job_retry_v1 AS r(job_id,attempts,status,next_attempt_at,last_error)
 VALUES(p_job,1,'pending',now()+interval '5 minutes',left(p_error,500))
 ON CONFLICT(job_id) DO UPDATE SET attempts=r.attempts+1,
 status=CASE WHEN r.attempts>=2 THEN 'failed' ELSE 'pending' END,
 next_attempt_at=now()+interval '5 minutes',last_error=EXCLUDED.last_error,updated_at=now();
 INSERT INTO private.synonym_collection_state_v1(entity_type,entity_id,job_id,status,reason)
 SELECT DISTINCT CASE WHEN i.expression_id IS NOT NULL THEN 'expression' ELSE 'lexeme' END,
   coalesce(i.expression_id,i.lexeme_id),p_job,'error','collection_failed'
 FROM public.lexeme_processing_items i WHERE i.job_id=p_job AND coalesce(i.expression_id,i.lexeme_id) IS NOT NULL
 ON CONFLICT(entity_type,entity_id) DO UPDATE SET job_id=EXCLUDED.job_id,status='error',reason=EXCLUDED.reason,checked_at=now();
END $function$
