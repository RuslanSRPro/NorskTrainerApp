-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.recalculate_job_progress(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare
  v_total integer;
  v_done integer;
  v_partial integer;
  v_failed integer;
  v_processing integer;
  v_awaiting_promotion integer;
  v_status text;
begin
  select count(*) into v_total from lexeme_processing_items where job_id = p_job_id;

  select count(*) into v_done from lexeme_processing_items
  where job_id = p_job_id and status = 'done' and current_stage != 'source_checks';

  select count(*) into v_awaiting_promotion from lexeme_processing_items
  where job_id = p_job_id and status = 'done' and current_stage = 'source_checks';

  select count(*) into v_partial from lexeme_processing_items where job_id = p_job_id and status = 'partial';
  select count(*) into v_failed from lexeme_processing_items where job_id = p_job_id and status = 'failed';
  select count(*) into v_processing from lexeme_processing_items where job_id = p_job_id and status in ('pending', 'processing');

  if v_processing > 0 then
    v_status := 'processing';
  elsif v_awaiting_promotion > 0 then
    v_status := 'processing';
  elsif v_failed = v_total then
    v_status := 'failed';
  elsif v_failed > 0 or v_partial > 0 then
    v_status := 'partial_ready';
  else
    v_status := 'ready';
  end if;

  update lexeme_processing_jobs
  set total_items = v_total, done_items = v_done, partial_items = v_partial,
      failed_items = v_failed, status = v_status, updated_at = now()
  where id = p_job_id;

  return jsonb_build_object('status', v_status, 'total', v_total, 'done', v_done,
    'awaiting_promotion', v_awaiting_promotion, 'partial', v_partial, 'failed', v_failed, 'processing', v_processing);
end;
$function$
