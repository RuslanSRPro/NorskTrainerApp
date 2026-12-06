-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer, p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_main_sense_ai_lease_v1(p_limit integer, p_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cfg private.d10_main_sense_ai_config_v1;
  v_left integer;
  v_items jsonb;
BEGIN
  SELECT * INTO v_cfg FROM private.d10_main_sense_ai_config_v1;
  v_left := greatest(v_cfg.daily_item_limit - (SELECT count(*) FROM private.d10_main_sense_ai_queue_v1
             WHERE finished_at > now() - interval '24 hours' AND status IN ('done', 'review')), 0);
  IF NOT v_cfg.enabled OR v_left = 0 THEN
    RETURN jsonb_build_object('ok', true, 'items', '[]'::jsonb, 'enabled', v_cfg.enabled, 'daily_left', v_left);
  END IF;
  WITH pick AS (
    SELECT q.lexeme_id FROM private.d10_main_sense_ai_queue_v1 q
    WHERE (q.status = 'pending' OR (q.status = 'leased' AND q.lease_until < now())) AND q.attempts < 3
    ORDER BY (p_job_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.lexeme_processing_items i
               WHERE i.job_id = p_job_id AND i.lexeme_id = q.lexeme_id)) DESC, q.requested_at
    LIMIT least(greatest(coalesce(p_limit, 20), 1), 40, v_left)
    FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE private.d10_main_sense_ai_queue_v1 q SET status = 'leased', lease_until = now() + interval '5 minutes',
      attempts = q.attempts + 1
    FROM pick WHERE q.lexeme_id = pick.lexeme_id
    RETURNING q.lexeme_id
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'lemma', l.lemma, 'pos', l.pos,
      'entries', private.d10_main_sense_entries_v1(l.id))), '[]'::jsonb)
  INTO v_items FROM upd JOIN public.lexemes l ON l.id = upd.lexeme_id;
  RETURN jsonb_build_object('ok', true, 'items', v_items, 'enabled', true, 'daily_left', v_left,
    'model', v_cfg.model, 'model_thinking', v_cfg.model_thinking, 'fallback_model', v_cfg.fallback_model,
    'fallback_thinking', v_cfg.fallback_thinking, 'batch_size', v_cfg.batch_size, 'batches_per_call', v_cfg.batches_per_call);
END $function$
