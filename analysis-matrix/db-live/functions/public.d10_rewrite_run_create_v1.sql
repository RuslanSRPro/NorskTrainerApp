-- live definition (pg_get_functiondef), overloads: 1

-- args: p_label text, p_batch_size integer
CREATE OR REPLACE FUNCTION public.d10_rewrite_run_create_v1(p_label text, p_batch_size integer DEFAULT 40)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_run uuid; v_cards integer; v_rows integer; v_batches integer;
BEGIN
  IF coalesce(btrim(p_label), '') = '' THEN RAISE EXCEPTION 'REWRITE_RUN_LABEL_REQUIRED'; END IF;
  INSERT INTO private.d10_rewrite_run_v1 (label) VALUES (btrim(p_label)) RETURNING id INTO v_run;
  INSERT INTO private.d10_rewrite_run_card_v1 (run_id, lexeme_id, expression_id, lemma, pos, homograph_key, had_uk, had_example)
  SELECT v_run, l.id, x.id, l.lemma, l.pos, nullif(l.homograph_key, ''),
    EXISTS (SELECT 1 FROM public.entity_translations t
            WHERE t.language_code = 'uk' AND nullif(btrim(t.translation), '') IS NOT NULL
              AND ((t.lexeme_id = l.id AND t.expression_id IS NULL) OR (x.id IS NOT NULL AND t.expression_id = x.id))),
    EXISTS (SELECT 1 FROM public.entity_examples e
            WHERE e.language_code = 'nb' AND e.example_text ~ '[[:alpha:]]'
              AND ((e.lexeme_id = l.id AND e.expression_id IS NULL) OR (x.id IS NOT NULL AND e.expression_id = x.id)))
  FROM public.lexemes l
  LEFT JOIN public.expression_catalog x ON l.pos = 'expression' AND x.lexeme_id = l.id
  WHERE coalesce(l.dictionary_status, 'active') <> 'excluded';
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  -- batches by distinct lemma (all parts of speech and homograph cards of a lemma go into the same batch)
  WITH lem AS (
    SELECT lower(btrim(lemma)) k, row_number() OVER (ORDER BY lower(btrim(lemma))) - 1 n
    FROM (SELECT DISTINCT lemma FROM private.d10_rewrite_run_card_v1 WHERE run_id = v_run) q
    GROUP BY lower(btrim(lemma)))
  UPDATE private.d10_rewrite_run_card_v1 c SET batch = (lem.n / greatest(coalesce(p_batch_size, 40), 1))::integer + 1
  FROM lem WHERE c.run_id = v_run AND lower(btrim(c.lemma)) = lem.k;
  SELECT count(DISTINCT lexeme_id), max(batch) INTO v_cards, v_batches FROM private.d10_rewrite_run_card_v1 WHERE run_id = v_run;
  RETURN jsonb_build_object('run_id', v_run, 'cards', v_cards, 'rows', v_rows, 'batches', v_batches);
END $function$
