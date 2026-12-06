-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_chain text, p_item_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_enrichment_residue_summary_v1(p_job_id uuid, p_chain text, p_item_ids uuid[])
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH requested AS (
    SELECT DISTINCT requested_id AS item_id FROM unnest(coalesce(p_item_ids,'{}'::uuid[])) requested_id
  ), states AS (
    SELECT r.item_id,s.status,s.attempt_count,s.next_retry_at,s.outcome_code,s.last_error
    FROM requested r LEFT JOIN private.d10_job_enrichment_item_state_v1 s
      ON s.job_id=p_job_id AND s.chain=p_chain AND s.item_id=r.item_id
  )
  SELECT jsonb_build_object(
    'ok',true,
    'total',count(*),
    'terminal',count(*) FILTER (WHERE status IN ('done','no_data','failed')),
    'done',count(*) FILTER (WHERE status='done'),
    'no_data',count(*) FILTER (WHERE status='no_data'),
    'failed',count(*) FILTER (WHERE status='failed'),
    'waiting',count(*) FILTER (WHERE status IS NULL OR status IN ('processing','retry')),
    'failed_items',coalesce(jsonb_agg(jsonb_build_object(
      'item_id',item_id,'outcome_code',outcome_code,'error',last_error)
      ORDER BY item_id) FILTER (WHERE status='failed'),'[]'::jsonb)
  ) FROM states;
$function$
