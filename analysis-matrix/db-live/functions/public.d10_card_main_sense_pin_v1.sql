-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_expression_id uuid, p_source text, p_entry_id text, p_homograph integer, p_current_entry_ids text[]
CREATE OR REPLACE FUNCTION public.d10_card_main_sense_pin_v1(p_lexeme_id uuid, p_expression_id uuid, p_source text, p_entry_id text, p_homograph integer, p_current_entry_ids text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v private.d10_card_main_sense_v1;
BEGIN
  IF (p_lexeme_id IS NULL) = (p_expression_id IS NULL) OR nullif(btrim(p_source), '') IS NULL
     OR nullif(btrim(p_entry_id), '') IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'INVALID_MAIN_SENSE_PIN');
  END IF;
  SELECT * INTO v FROM private.d10_card_main_sense_v1 m
  WHERE m.source = p_source AND ((p_lexeme_id IS NOT NULL AND m.lexeme_id = p_lexeme_id)
                              OR (p_expression_id IS NOT NULL AND m.expression_id = p_expression_id))
  FOR UPDATE;
  IF FOUND AND (v.reason = 'confirmed' OR v.main_ref = ANY (coalesce(p_current_entry_ids, '{}'::text[]))) THEN
    -- the homograph decision may become known later (null -> hom-N); a confirmed pin is never changed here
    IF v.reason <> 'confirmed' AND v.main_ref = p_entry_id AND v.homograph IS DISTINCT FROM p_homograph THEN
      UPDATE private.d10_card_main_sense_v1 SET homograph = p_homograph WHERE id = v.id;
    END IF;
    RETURN jsonb_build_object('ok', true, 'action', 'kept', 'main_ref', v.main_ref, 'reason', v.reason);
  END IF;
  IF FOUND THEN
    UPDATE private.d10_card_main_sense_v1 SET
      history = history || jsonb_build_array(jsonb_build_object('main_ref', main_ref, 'reason', reason, 'decided_at', decided_at)),
      main_ref = p_entry_id, homograph = p_homograph, reason = 'lexin_order_repinned', decided_at = now()
    WHERE id = v.id;
    RETURN jsonb_build_object('ok', true, 'action', 'repinned', 'main_ref', p_entry_id, 'previous', v.main_ref);
  END IF;
  INSERT INTO private.d10_card_main_sense_v1 (lexeme_id, expression_id, source, main_ref, homograph, reason)
  VALUES (p_lexeme_id, p_expression_id, p_source, p_entry_id, p_homograph,
          CASE WHEN p_source = 'lexin' THEN 'lexin_order' ELSE 'first_ordinary' END);
  RETURN jsonb_build_object('ok', true, 'action', 'pinned', 'main_ref', p_entry_id);
END $function$
