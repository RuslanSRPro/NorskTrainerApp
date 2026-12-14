-- Prefer the structured per-item failure and keep historic diagnostics readable.
DO $migration$
DECLARE
  target regprocedure := 'public.get_job_problem_items_v1(uuid)'::regprocedure;
  definition text := replace(pg_get_functiondef(target), chr(13), '');
  old_line text := concat('      || coalesce('' - '' || substring(s.last_error FROM ',
    $pattern$'review_reason\\\\?":\\s*\\\\?"([^"\\\\]{1,250})'), '')$pattern$);
  new_line text;
BEGIN
  -- Keep the original legacy expression verbatim as a fallback.
  new_line := $line$      || coalesce(' - ' || left(coalesce(
        CASE WHEN s.outcome_code = 'continuation_wait_exhausted'
          THEN nullif(s.last_error, '') END,
        nullif(s.result_evidence #>> '{failure,reason}', ''),
        nullif(rv.data->>'review_reason', '')
      ), 500),$line$ || E'\n' || substr(old_line, length('      || coalesce(') + 1);
  IF strpos(definition, '{failure,reason}') > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(definition, old_line)) <> 2 THEN
    RAISE EXCEPTION 'D10 refusal report anchor mismatch';
  END IF;
  EXECUTE replace(definition, old_line, new_line);
END;
$migration$;
