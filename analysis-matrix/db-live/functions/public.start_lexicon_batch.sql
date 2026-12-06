-- live definition (pg_get_functiondef), overloads: 1

-- args: p_run_id text, p_batch_id text, p_worker_name text, p_entity_table text, p_entity_type text, p_batch_size integer, p_metadata jsonb
CREATE OR REPLACE FUNCTION public.start_lexicon_batch(p_run_id text, p_batch_id text, p_worker_name text, p_entity_table text DEFAULT NULL::text, p_entity_type text DEFAULT NULL::text, p_batch_size integer DEFAULT NULL::integer, p_metadata jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.lexicon_batch_progress (
    run_id,
    batch_id,
    worker_name,
    entity_table,
    entity_type,
    status,
    batch_size,
    started_at,
    metadata,
    updated_at
  )
  values (
    p_run_id,
    p_batch_id,
    p_worker_name,
    p_entity_table,
    p_entity_type,
    'running',
    p_batch_size,
    now(),
    p_metadata,
    now()
  )
  on conflict (run_id, batch_id, worker_name)
  do update set
    status = 'running',
    started_at = coalesce(public.lexicon_batch_progress.started_at, now()),
    batch_size = excluded.batch_size,
    metadata = excluded.metadata,
    updated_at = now();
end;
$function$
