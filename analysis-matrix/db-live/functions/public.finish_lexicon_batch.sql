-- live definition (pg_get_functiondef), overloads: 1

-- args: p_run_id text, p_batch_id text, p_worker_name text, p_status text, p_processed_count integer, p_updated_count integer, p_inserted_count integer, p_failed_count integer, p_error_message text, p_metadata jsonb
CREATE OR REPLACE FUNCTION public.finish_lexicon_batch(p_run_id text, p_batch_id text, p_worker_name text, p_status text, p_processed_count integer DEFAULT 0, p_updated_count integer DEFAULT 0, p_inserted_count integer DEFAULT 0, p_failed_count integer DEFAULT 0, p_error_message text DEFAULT NULL::text, p_metadata jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  update public.lexicon_batch_progress
  set
    status = p_status,
    processed_count = p_processed_count,
    updated_count = p_updated_count,
    inserted_count = p_inserted_count,
    failed_count = p_failed_count,
    error_message = p_error_message,
    metadata = coalesce(metadata, '{}'::jsonb) || coalesce(p_metadata, '{}'::jsonb),
    finished_at = case when p_status in ('finished', 'failed') then now() else finished_at end,
    updated_at = now()
  where run_id = p_run_id
    and batch_id = p_batch_id
    and worker_name = p_worker_name;
end;
$function$
