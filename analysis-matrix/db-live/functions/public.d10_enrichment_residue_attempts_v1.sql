-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_chain text, p_item_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_enrichment_residue_attempts_v1(p_job_id uuid, p_chain text, p_item_ids uuid[])
 RETURNS TABLE(item_id uuid, status text, attempt_count integer, next_retry_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT r.id, s.status, coalesce(s.attempt_count, 0), s.next_retry_at
  FROM (SELECT DISTINCT unnest(coalesce(p_item_ids, '{}'::uuid[])) AS id) r
  LEFT JOIN private.d10_job_enrichment_item_state_v1 s
    ON s.job_id = p_job_id AND s.chain = p_chain AND s.item_id = r.id
  WHERE r.id IS NOT NULL
  ORDER BY r.id;
$function$
