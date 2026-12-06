-- live definition (pg_get_functiondef), overloads: 1

-- args: p_limit integer, p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_expr_category_lease_v2(p_limit integer, p_job_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_cfg private.d10_expr_category_config_v1;
  v_left integer;
  v_items jsonb;
BEGIN
  SELECT * INTO v_cfg FROM private.d10_expr_category_config_v1;
  v_left := greatest(v_cfg.daily_item_limit - (SELECT count(*) FROM private.d10_expr_category_queue_v1
             WHERE finished_at > now() - interval '24 hours' AND status IN ('done', 'review')), 0);
  IF NOT v_cfg.enabled OR v_left = 0 THEN
    RETURN jsonb_build_object('ok', true, 'items', '[]'::jsonb, 'enabled', v_cfg.enabled, 'daily_left', v_left);
  END IF;
  WITH pick AS (
    SELECT q.expression_id FROM private.d10_expr_category_queue_v1 q
    WHERE (q.status = 'pending' OR (q.status = 'leased' AND q.lease_until < now())) AND q.attempts < 3
    ORDER BY (p_job_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.lexeme_processing_items i
               WHERE i.job_id = p_job_id AND i.expression_id = q.expression_id)) DESC,
             (q.reason = 'missing') DESC, q.requested_at
    LIMIT least(greatest(coalesce(p_limit, 25), 1), 50, v_left)
    FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE private.d10_expr_category_queue_v1 q SET status = 'leased', lease_until = now() + interval '5 minutes',
      attempts = q.attempts + 1
    FROM pick WHERE q.expression_id = pick.expression_id
    RETURNING q.expression_id, q.reason
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'lemma', e.lemma, 'reason', upd.reason,
      'gloss', left(coalesce(nullif(e.raw_sources->>'definition_preview', ''), nullif(e.raw_sources->'glosses'->0->>'gloss', ''),
                             nullif(e.verification_evidence->>'definition_preview', '')), 300),
      'translations', (SELECT left(string_agg(t.translation, '; ' ORDER BY t.language_code, t.translation), 200)
                       FROM (SELECT DISTINCT t.language_code, t.translation FROM public.entity_translations t
                             WHERE t.expression_id = e.id AND t.language_code IN ('uk', 'en') LIMIT 4) t),
      -- C-1117-11: the nouns the expression is bound to (the AI says for each whether it is the semantic core)
      'nouns', (SELECT coalesce(jsonb_agg(jsonb_build_object('root_lexeme_id', n.root_lexeme_id, 'lemma', n.lemma)
                  ORDER BY n.lemma), '[]'::jsonb) FROM private.d10_expr_noun_roots_v1(e.id) n))), '[]'::jsonb)
  INTO v_items FROM upd JOIN public.expression_catalog e ON e.id = upd.expression_id;
  RETURN jsonb_build_object('ok', true, 'items', v_items, 'enabled', true, 'daily_left', v_left,
    'model', v_cfg.model, 'model_thinking', v_cfg.model_thinking, 'fallback_model', v_cfg.fallback_model,
    'fallback_thinking', v_cfg.fallback_thinking, 'batch_size', v_cfg.batch_size, 'batches_per_call', v_cfg.batches_per_call);
END $function$
