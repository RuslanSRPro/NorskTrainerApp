-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_card_identity_job_sweep_v1(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
 SET statement_timeout TO '15s'
AS $function$
DECLARE v_ids uuid[]; v_out jsonb;
BEGIN
  SELECT coalesce(array_agg(DISTINCT q.c), '{}') INTO v_ids FROM (
    SELECT coalesce(i.lexeme_id, e.lexeme_id) c FROM public.lexeme_processing_items i
    LEFT JOIN public.expression_catalog e ON e.id = i.expression_id
    WHERE i.job_id = p_job_id AND coalesce(i.lexeme_id, e.lexeme_id) IS NOT NULL LIMIT 1000) q;
  SELECT coalesce(jsonb_agg(to_jsonb(s)), '[]'::jsonb) INTO v_out FROM public.d10_card_identity_sweep_v1(v_ids, p_job_id, false) s;
  RETURN jsonb_build_object('ok', true, 'cards', cardinality(v_ids), 'actions', v_out);
END $function$
