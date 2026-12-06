-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.get_job_progress(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare
  v_total_items integer;
  v_done_items integer;
  v_pending_items integer;
  v_failed_items integer;
  v_stuck_items integer;
  v_pending_checks integer;
  v_progress_ratio numeric;
  v_progress_percent numeric;
  v_supervisor_stage text;
  v_ready_for_promotion boolean;
  v_has_stuck_items boolean;
  v_status text;
begin
  select count(*) into v_total_items
  from lexeme_processing_items
  where job_id = p_job_id;

  select count(*) into v_done_items
  from lexeme_processing_items
  where job_id = p_job_id and status = 'done';

  select count(*) into v_pending_items
  from lexeme_processing_items
  where job_id = p_job_id and status in ('pending', 'processing');

  select count(*) into v_failed_items
  from lexeme_processing_items
  where job_id = p_job_id and status = 'failed';

  select count(*) into v_pending_checks
  from lexeme_source_checks
  where job_id = p_job_id
    and status in ('pending', 'processing', 'retry_scheduled');

  -- "Зависшие" checks: processing дольше 5 минут без обновления.
  -- Консервативная эвристика — уточнить при необходимости под реальную
  -- схему lexeme_source_checks (next_retry_at/max_attempts), если понадобится
  -- более точная детекция.
  select count(*) into v_stuck_items
  from lexeme_source_checks
  where job_id = p_job_id
    and status = 'processing'
    and updated_at < now() - interval '5 minutes';

  v_progress_ratio := case when v_total_items > 0
    then round(v_done_items::numeric / v_total_items, 4)
    else 0 end;
  v_progress_percent := round(v_progress_ratio * 100, 1);

  -- Ключевое решение: готовность = pipeline_supervisor_state.stage = 'done',
  -- единственный источник истины о полном завершении ВСЕГО пайплайна
  -- (verification + все 8 enrichment-цепочек + audit), а не более ранняя
  -- точка вроде promotion. Закрывает риск "клиент видит результат раньше
  -- времени" на уровне определения, а не только на уровне кода get-job-status.
  select stage into v_supervisor_stage
  from pipeline_supervisor_state
  where job_id = p_job_id;

  v_ready_for_promotion := coalesce(v_supervisor_stage = 'done', false);
  v_has_stuck_items := v_stuck_items > 0;

  v_status := case
    when v_supervisor_stage = 'needs_manual_review' then 'needs_manual_review'
    when v_ready_for_promotion then 'ready'
    when v_supervisor_stage is null then 'not_started'
    else 'processing'
  end;

  return jsonb_build_object(
    'job_id', p_job_id,
    'total_items', v_total_items,
    'done_items', v_done_items,
    'pending_items', v_pending_items,
    'failed_items', v_failed_items,
    'stuck_items', v_stuck_items,
    'pending_checks', v_pending_checks,
    'progress_ratio', v_progress_ratio,
    'progress_percent', v_progress_percent,
    'ready_for_promotion', v_ready_for_promotion,
    'has_stuck_items', v_has_stuck_items,
    'status', v_status
  );
end;
$function$
