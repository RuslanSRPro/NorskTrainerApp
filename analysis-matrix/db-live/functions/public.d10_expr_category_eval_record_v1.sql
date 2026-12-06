-- live definition (pg_get_functiondef), overloads: 1

-- args: p_rows jsonb
CREATE OR REPLACE FUNCTION public.d10_expr_category_eval_record_v1(p_rows jsonb)
 RETURNS integer
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH ins AS (
    INSERT INTO private.d10_expr_category_eval_v1 (run_id, model, thinking, batch_no, expression_id, lemma, reference,
      answer, confidence, tokens_in, tokens_out, tokens_thought, batch_ms, batch_size, error)
    SELECT r.run_id, r.model, r.thinking, r.batch_no, r.expression_id, r.lemma, r.reference, r.answer, r.confidence,
      r.tokens_in, r.tokens_out, r.tokens_thought, r.batch_ms, r.batch_size, r.error
    FROM jsonb_to_recordset(p_rows) AS r(run_id text, model text, thinking text, batch_no integer, expression_id uuid,
      lemma text, reference text, answer text, confidence text, tokens_in integer, tokens_out integer,
      tokens_thought integer, batch_ms integer, batch_size integer, error text)
    RETURNING 1
  )
  SELECT count(*)::integer FROM ins
$function$
