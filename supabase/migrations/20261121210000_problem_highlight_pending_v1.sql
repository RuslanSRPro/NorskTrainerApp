BEGIN;
DO $patch$
DECLARE old_def text; needle text := '  RETURN QUERY SELECT DISTINCT o.lemma'; addition text;
BEGIN
 SELECT replace(pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure),chr(13),'') INTO old_def;
 IF position('C-1121-15 highlight_pending' IN old_def)>0 THEN RETURN; END IF;
 IF (length(old_def)-length(replace(old_def,needle,'')))/length(needle) <> 1 THEN
   RAISE EXCEPTION 'Problem report patch anchor must match exactly once';
 END IF;
 addition := $insert$
  -- C-1121-15 highlight_pending: approved text remains usable.
  INSERT INTO d10_jp_out
  SELECT DISTINCT it.lemma,it.kind,'highlight_pending',
    'Example and translation accepted; highlights await repair',
    CASE WHEN pi.expression_id IS NULL THEN it.card END
  FROM d10_jp_items it
  JOIN public.lexeme_processing_items pi ON pi.id=it.item_id
  JOIN public.entity_examples e ON
    (pi.expression_id IS NOT NULL AND e.expression_id=pi.expression_id)
    OR (pi.expression_id IS NULL AND e.lexeme_id=it.card)
  WHERE e.enrichment_evidence#>>'{review,highlight_review,status}'='pending'
    AND e.enrichment_evidence#>>'{review,status}'='accepted'
    AND greatest(e.created_at,e.updated_at)>=(SELECT j.created_at FROM public.lexeme_processing_jobs j WHERE j.id=p_job_id);

$insert$;
 EXECUTE replace(old_def,needle,addition||needle);
END $patch$;
COMMIT;
