-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_head_lexeme_ids uuid[], p_evidence jsonb
CREATE OR REPLACE FUNCTION public.d10_publish_compound_head_forms_v1(p_lexeme_id uuid, p_head_lexeme_ids uuid[], p_evidence jsonb DEFAULT '{}'::jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_lexeme record;
  v_parts text[];
  v_head text;
  v_prefix text;
  v_signatures integer;
  v_heads uuid[];
  v_rep uuid;
  v_articles bigint[];
  v_rows integer;
BEGIN
  SELECT l.id, l.lemma, l.pos INTO v_lexeme FROM public.lexemes l WHERE l.id = p_lexeme_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING errcode = 'P0002', message = 'LEXEME_NOT_FOUND';
  END IF;
  IF EXISTS (SELECT 1 FROM public.lexeme_form_display_v2 f WHERE f.lexeme_id = p_lexeme_id) THEN
    RAISE EXCEPTION USING errcode = '55000', message = 'OWN_FORMS_EXIST';
  END IF;

  v_parts := public.d10_verified_compound_parts(p_lexeme_id, v_lexeme.lemma);
  IF coalesce(cardinality(v_parts), 0) < 2 THEN
    RAISE EXCEPTION USING errcode = '55000', message = 'NO_VERIFIED_SPLIT';
  END IF;
  v_head := lower(v_parts[cardinality(v_parts)]);
  v_prefix := array_to_string(v_parts[1:cardinality(v_parts) - 1], '');

  v_heads := ARRAY(SELECT DISTINCT unnest(p_head_lexeme_ids) ORDER BY 1);
  IF coalesce(cardinality(v_heads), 0) = 0 THEN
    RAISE EXCEPTION USING errcode = '22023', message = 'HEAD_REQUIRED';
  END IF;
  IF EXISTS (
    SELECT 1 FROM unnest(v_heads) h(id)
    LEFT JOIN public.lexemes l ON l.id = h.id
    WHERE l.id IS NULL OR lower(btrim(l.lemma)) <> v_head OR l.pos <> v_lexeme.pos
       OR NOT EXISTS (SELECT 1 FROM public.lexeme_form_display_v2 f
                      WHERE f.lexeme_id = h.id AND f.dictionary_code = 'bm')
  ) THEN
    RAISE EXCEPTION USING errcode = '55000', message = 'HEAD_CARD_MISMATCH';
  END IF;

  -- every head card must give the same forms
  SELECT count(DISTINCT sig) INTO v_signatures FROM (
    SELECT f.lexeme_id,
      string_agg(f.form_key || '=' || array_to_string(f.primary_values, ',') || '|'
                 || array_to_string(f.alternative_values, ','), ';' ORDER BY f.form_key) AS sig
    FROM public.lexeme_form_display_v2 f
    WHERE f.lexeme_id = ANY (v_heads) AND f.dictionary_code = 'bm'
    GROUP BY f.lexeme_id
  ) s;
  IF v_signatures <> 1 THEN
    RAISE EXCEPTION USING errcode = '55000', message = 'HEAD_FORMS_DIVERGE';
  END IF;
  -- only single-word forms can take the prefix ("har kjørt" cannot)
  IF EXISTS (
    SELECT 1 FROM public.lexeme_form_display_v2 f,
      unnest(f.primary_values || f.alternative_values) v
    WHERE f.lexeme_id = ANY (v_heads) AND v ~ '\\s'
  ) THEN
    RAISE EXCEPTION USING errcode = '55000', message = 'HEAD_FORM_NOT_SINGLE_WORD';
  END IF;

  v_rep := v_heads[1];
  SELECT array_agg(DISTINCT a ORDER BY a) INTO v_articles
  FROM public.lexeme_form_display_v2 f, unnest(f.article_ids) a
  WHERE f.lexeme_id = ANY (v_heads);

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('d10_compound:' || p_lexeme_id::text, 0));
  DELETE FROM public.lexeme_compound_head_forms_v1 h WHERE h.lexeme_id = p_lexeme_id;

  INSERT INTO public.lexeme_compound_head_forms_v1 (
    lexeme_id, form_key, pos, lemma, primary_values, alternative_values,
    accepted_articles, regularity_marker, display_order, compound_parts,
    headword, head_lemma, head_lexeme_ids, head_article_ids, prefix_surface,
    evidence, updated_at
  )
  SELECT p_lexeme_id, f.form_key, v_lexeme.pos, v_lexeme.lemma,
    ARRAY(SELECT v_prefix || x FROM unnest(f.primary_values) WITH ORDINALITY u(x, o) ORDER BY o),
    ARRAY(SELECT v_prefix || x FROM unnest(f.alternative_values) WITH ORDINALITY u(x, o) ORDER BY o),
    coalesce(f.accepted_articles, '{}'::text[]),
    f.regularity_marker, f.display_order, v_parts, v_lexeme.lemma, v_head,
    v_heads, coalesce(v_articles, '{}'::bigint[]), v_prefix,
    coalesce(p_evidence, '{}'::jsonb), now()
  FROM public.lexeme_form_display_v2 f
  WHERE f.lexeme_id = v_rep AND f.dictionary_code = 'bm'
    AND cardinality(f.primary_values) > 0;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN v_rows;
END;
$function$
