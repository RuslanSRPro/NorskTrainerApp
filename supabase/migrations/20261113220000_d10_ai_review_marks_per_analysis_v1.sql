-- 20261113220000_d10_ai_review_marks_per_analysis_v1.sql
-- D10 13.11.2026, C-1113-19 (вопрос 3, D17; M020).
-- Отметка «ИИ отклонил, на проверку» (private.d10_ai_review_rejections_v1) общая и без привязки ко времени. Её читают
-- аудитор завершения (d10_ai_review_marked_v1: слово с отметкой и пробелом только в переводе / примере = завершено,
-- без дообработки), отчёт задачи (pipeline-supervisor) и снимок контракта (get_completion_evidence_snapshot_v1).
-- Если в Аудите цепочка ИИ до слова не дошла (сбой, таймаут), старая отметка прошлой задачи делала слово завершённым.
-- Теперь: d10_reset_ai_review_marks_for_job_v1(job) — job-orchestrator вызывает её перед обогащением; отметки слов этой
-- задачи, записанные ДО начала задачи, переносятся в историю (private.d10_ai_review_rejection_history_v1) и удаляются.
-- Отметка снова появится, только если ИИ откажет в этом анализе. Читатели отметок не меняются.

CREATE TABLE IF NOT EXISTS private.d10_ai_review_rejection_history_v1 (
  id bigserial PRIMARY KEY,
  lexeme_id uuid NOT NULL,
  row_data jsonb NOT NULL,
  reset_job_id uuid NOT NULL,
  reset_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON private.d10_ai_review_rejection_history_v1 FROM PUBLIC;
CREATE INDEX IF NOT EXISTS d10_ai_review_rejection_history_v1_lexeme_idx
  ON private.d10_ai_review_rejection_history_v1 (lexeme_id);

CREATE OR REPLACE FUNCTION public.d10_reset_ai_review_marks_for_job_v1(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_started timestamptz;
  v_n integer := 0;
BEGIN
  IF p_job_id IS NULL THEN RAISE EXCEPTION 'INVALID_JOB_ID'; END IF;
  SELECT j.created_at INTO v_started FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF v_started IS NULL THEN RETURN 0; END IF;

  WITH gone AS (
    DELETE FROM private.d10_ai_review_rejections_v1 rr
    WHERE rr.recorded_at < v_started
      AND rr.lexeme_id IN (SELECT DISTINCT i.lexeme_id FROM public.lexeme_processing_items i
                           WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL)
    RETURNING rr.*
  ), saved AS (
    INSERT INTO private.d10_ai_review_rejection_history_v1 (lexeme_id, row_data, reset_job_id)
    SELECT g.lexeme_id, to_jsonb(g), p_job_id FROM gone g
    RETURNING 1
  )
  SELECT count(*) INTO v_n FROM saved;
  RETURN v_n;
END;
$function$;

REVOKE ALL ON FUNCTION public.d10_reset_ai_review_marks_for_job_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_reset_ai_review_marks_for_job_v1(uuid) TO service_role;
