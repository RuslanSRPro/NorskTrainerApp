-- live definition (pg_get_functiondef), overloads: 1

-- args: p_item_id uuid
CREATE OR REPLACE FUNCTION public.recalculate_lexeme_processing_item(p_item_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_total integer;
  v_done integer;
  v_not_found integer;
  v_failed integer;
  v_retry integer;
  v_processing integer;
  v_pending integer;
  v_success integer;
  v_status text;
  v_job_id uuid;
BEGIN
  SELECT job_id
  INTO v_job_id
  FROM lexeme_processing_items
  WHERE id = p_item_id;

  IF v_job_id IS NULL THEN
    RETURN;
  END IF;

  SELECT
    count(*)::integer,
    count(*) FILTER (WHERE c.status = 'done')::integer,
    count(*) FILTER (WHERE c.status = 'not_found')::integer,
    count(*) FILTER (WHERE c.status = 'failed')::integer,
    count(*) FILTER (WHERE c.status = 'retry_scheduled')::integer,
    count(*) FILTER (WHERE c.status = 'processing')::integer,
    count(*) FILTER (WHERE c.status = 'pending')::integer,
    count(*) FILTER (
      WHERE c.status = 'done'
        AND (
          c.found = true
          OR c.registered_entry = true
          OR c.whole_unit_match = true
          OR c.component_match = true
          OR c.usage_match = true
        )
    )::integer
  INTO
    v_total, v_done, v_not_found, v_failed,
    v_retry, v_processing, v_pending, v_success
  FROM lexeme_source_checks c
  WHERE c.item_id = p_item_id;

  IF v_total = 0 THEN
    v_status := 'pending';
  ELSIF v_processing > 0 THEN
    v_status := 'processing';
  ELSIF v_pending > 0 THEN
    v_status := 'pending';
  ELSIF v_retry > 0 THEN
    v_status := 'retry_scheduled';
  ELSIF v_failed > 0 THEN
    IF v_success > 0 THEN
      v_status := 'partial';
    ELSE
      v_status := 'failed';
    END IF;
  ELSIF v_success > 0 THEN
    v_status := 'done';
  ELSIF v_not_found = v_total THEN
    v_status := 'failed';
  ELSE
    v_status := 'partial';
  END IF;

  UPDATE lexeme_processing_items AS i
  SET
    status = v_status,
    -- D10 27.10.2026: a waiting surface probe keeps its own stage
    current_stage = CASE WHEN i.current_stage IN ('semantic_audit','admission_gate','surface_probe')
      THEN i.current_stage ELSE 'source_checks' END,
    finished_at = CASE
      WHEN v_status IN ('done', 'partial', 'failed')
        THEN coalesce(i.finished_at, now())
      ELSE NULL
    END,
    result_summary = coalesce(i.result_summary, '{}'::jsonb) || jsonb_build_object(
      'total_source_checks', v_total,
      'done', v_done,
      'not_found', v_not_found,
      'failed', v_failed,
      'retry_scheduled', v_retry,
      'processing', v_processing,
      'pending', v_pending,
      'successful_evidence', v_success
    )
  WHERE i.id = p_item_id
    -- D10_recalc_on_change_v1 (12.11.2026): the item row is written only when something changed. The job is
    -- then recalculated once, by the item trigger (trg_processing_items_recalculate_job); the explicit second
    -- recalculation that was here is removed (it doubled every recalculation of the job).
    AND (i.status IS DISTINCT FROM v_status
      OR i.current_stage IS DISTINCT FROM (CASE WHEN i.current_stage IN ('semantic_audit','admission_gate','surface_probe')
        THEN i.current_stage ELSE 'source_checks' END)
      OR (v_status IN ('done', 'partial', 'failed') AND i.finished_at IS NULL)
      OR (v_status NOT IN ('done', 'partial', 'failed') AND i.finished_at IS NOT NULL)
      OR (i.result_summary->>'total_source_checks') IS DISTINCT FROM v_total::text
      OR (i.result_summary->>'done') IS DISTINCT FROM v_done::text
      OR (i.result_summary->>'not_found') IS DISTINCT FROM v_not_found::text
      OR (i.result_summary->>'failed') IS DISTINCT FROM v_failed::text
      OR (i.result_summary->>'retry_scheduled') IS DISTINCT FROM v_retry::text
      OR (i.result_summary->>'processing') IS DISTINCT FROM v_processing::text
      OR (i.result_summary->>'pending') IS DISTINCT FROM v_pending::text
      OR (i.result_summary->>'successful_evidence') IS DISTINCT FROM v_success::text);
END;
$function$
