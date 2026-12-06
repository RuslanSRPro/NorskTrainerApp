-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_card_lexeme_id uuid, p_main_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.d10_inject_homograph_item_v1(p_job_id uuid, p_card_lexeme_id uuid, p_main_lexeme_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_card public.lexemes%rowtype;
  v_item uuid;
  v_claimed integer;
BEGIN
  SELECT * INTO v_card FROM public.lexemes WHERE id = p_card_lexeme_id;
  IF NOT FOUND OR v_card.homograph_key = '' THEN RAISE EXCEPTION 'HOMOGRAPH_CARD_INVALID'; END IF;

  INSERT INTO private.d10_job_homograph_injections_v1 (job_id, card_lexeme_id, main_lexeme_id)
  VALUES (p_job_id, p_card_lexeme_id, p_main_lexeme_id)
  ON CONFLICT (job_id, card_lexeme_id) DO NOTHING;
  GET DIAGNOSTICS v_claimed = ROW_COUNT;
  IF v_claimed = 0 THEN
    SELECT item_id INTO v_item FROM private.d10_job_homograph_injections_v1
    WHERE job_id = p_job_id AND card_lexeme_id = p_card_lexeme_id;
    RETURN v_item;
  END IF;

  INSERT INTO public.lexeme_processing_items (
    job_id, lexeme_id, raw_input, normalized_input, normalized_lemma, surface_form,
    pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
  -- The item starts without lexeme_id, like a token from the text; its source
  -- checks carry the card, so the Ordbøkene check is bound to the card's
  -- article and promotion picks the card by that article.
  VALUES (p_job_id, NULL, v_card.lemma, lower(btrim(v_card.lemma)),
    lower(btrim(v_card.lemma)), v_card.lemma, v_card.pos, 'token', 'pending',
    'source_checks', 0, 3,
    jsonb_build_object('match_strategy', 'homograph_card', 'homograph_key', v_card.homograph_key,
      'main_lexeme_id', p_main_lexeme_id,
      'card_article_ids', to_jsonb(public.d10_lexeme_article_ids_v1(p_card_lexeme_id))))
  RETURNING id INTO v_item;

  UPDATE private.d10_job_homograph_injections_v1 SET item_id = v_item
  WHERE job_id = p_job_id AND card_lexeme_id = p_card_lexeme_id;

  INSERT INTO public.lexeme_source_checks (
    job_id, item_id, lexeme_id, source, stage, query, surface_form,
    query_type, status, attempt_count, max_attempts, evidence, urls, verification_version)
  SELECT p_job_id, v_item, p_card_lexeme_id, s, 'lemma', lower(btrim(v_card.lemma)), v_card.lemma,
    'token', 'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
  FROM unnest(ARRAY['NAOB', 'Ordbokene', 'Lexin', 'Språkrådet', 'Wiktionary']) AS s;

  UPDATE public.lexeme_processing_jobs j
  SET total_items = (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id),
      updated_at = now()
  WHERE j.id = p_job_id;
  RETURN v_item;
END
$function$
