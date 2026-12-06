-- live definition (pg_get_functiondef), overloads: 1

-- args: p_items jsonb
CREATE OR REPLACE FUNCTION public.d10_synonym_fit_request_v1(p_items jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE r jsonb; v_tr jsonb; v_key text; v_out jsonb := '[]'::jsonb; v_row private.synonym_sense_fit_v1%rowtype;
  v_type text; v_id uuid; v_sense text; v_lemma text; v_pos text; v_sense_key text; v_article bigint; v_ctx jsonb;
BEGIN
  -- D10_synonym_stable_v2 (02.11.2026): one evaluation per card + STABLE sense id (Ordbokene article + path +
  -- definition number; text only when the sense is not in an article), part of speech, the pipeline translation
  -- list and the fit check version. The same sense described from either side of a pair gets the same key.
  -- D10_synonym_stable_v3: the key also holds the CONTENT of the sense (normalized definition text and its
  -- context: the sense group from the article, or the given context for senses outside an article). A refined
  -- definition or context gives a new key -> a new evaluation; the old one is no longer used.
  FOR r IN SELECT * FROM jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) LOOP
    v_type := r->>'entity_type'; v_id := (r->>'entity_id')::uuid; v_sense := btrim(coalesce(r->>'sense_text', ''));
    IF v_type NOT IN ('lexeme','expression') OR v_id IS NULL OR v_sense = '' THEN
      v_out := v_out || jsonb_build_array(jsonb_build_object('ref', r->'ref', 'error', 'invalid_item'));
      CONTINUE;
    END IF;
    -- D10_synonym_v12_v1: all dictionary translations for v12 requests (the key holds them, so a new evaluation)
    v_tr := CASE WHEN (r->>'all_translations') = 'true' THEN private.synonym_card_all_translations_v1(v_type, v_id)
                 ELSE private.synonym_card_translations_v1(v_type, v_id) END;
    IF v_type = 'expression' THEN SELECT x.lemma, 'expression' INTO v_lemma, v_pos FROM public.expression_catalog x WHERE x.id = v_id;
    ELSE SELECT l.lemma, l.pos INTO v_lemma, v_pos FROM public.lexemes l WHERE l.id = v_id; END IF;
    v_article := CASE WHEN (r->>'article_id') ~ '^[0-9]+$' THEN (r->>'article_id')::bigint END;
    v_sense_key := coalesce(nullif(r->>'sense_key', ''), private.synonym_sense_key_v1(v_type, v_id, v_article, v_sense, r->>'context'));
    v_article := coalesce(v_article, CASE WHEN v_sense_key ~ ':a[0-9]+:' THEN substring(v_sense_key from ':a([0-9]+):')::bigint END);
    v_ctx := coalesce(private.synonym_sense_group_v1(v_article, v_sense),
      CASE WHEN jsonb_typeof(r->'contexts') = 'array' THEN r->'contexts' ELSE '[]'::jsonb END
        || CASE WHEN nullif(btrim(r->>'context'), '') IS NOT NULL THEN jsonb_build_array('context: ' || btrim(r->>'context')) ELSE '[]'::jsonb END);
    v_key := private.synonym_fit_key_v3(v_sense_key, v_pos, v_sense, v_ctx, v_tr);
    INSERT INTO private.synonym_sense_fit_v1 (fit_key, sense_key, entity_type, entity_id, card_lexeme_id, lemma, part_of_speech, sense_text,
      contexts, tr_uk, tr_en, status, fit, decided_at, prompt_version)
    SELECT v_key, v_sense_key, v_type, v_id, (v_tr->>'card')::uuid, v_lemma, v_pos, v_sense,
      v_ctx,
      ARRAY(SELECT jsonb_array_elements_text(v_tr->'uk')), ARRAY(SELECT jsonb_array_elements_text(v_tr->'en')),
      CASE WHEN jsonb_array_length(v_tr->'uk') = 0 OR jsonb_array_length(v_tr->'en') = 0 THEN 'done' ELSE 'queued' END,
      CASE WHEN jsonb_array_length(v_tr->'uk') = 0 OR jsonb_array_length(v_tr->'en') = 0 THEN 'no_match' END,
      CASE WHEN jsonb_array_length(v_tr->'uk') = 0 OR jsonb_array_length(v_tr->'en') = 0 THEN now() END,
      CASE WHEN jsonb_array_length(v_tr->'uk') = 0 OR jsonb_array_length(v_tr->'en') = 0 THEN 'rule:no_pipeline_translation' END
    ON CONFLICT (fit_key) DO NOTHING;
    IF FOUND THEN
      INSERT INTO private.synonym_sense_fit_events_v1 (fit_key, event, after_row)
      SELECT v_key, 'created', to_jsonb(f) FROM private.synonym_sense_fit_v1 f WHERE f.fit_key = v_key;
    END IF;
    SELECT * INTO v_row FROM private.synonym_sense_fit_v1 WHERE fit_key = v_key;
    v_out := v_out || jsonb_build_array(jsonb_build_object('ref', r->'ref', 'fit_key', v_key, 'sense_key', v_sense_key, 'status', v_row.status,
      'fit', v_row.fit, 'chosen_uk', v_row.chosen_uk, 'chosen_en', v_row.chosen_en));
  END LOOP;
  RETURN v_out;
END
$function$
