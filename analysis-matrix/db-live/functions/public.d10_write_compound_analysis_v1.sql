-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_parts text[], p_links text[], p_source text, p_confidence numeric, p_evidence jsonb
CREATE OR REPLACE FUNCTION public.d10_write_compound_analysis_v1(p_lexeme_id uuid, p_parts text[], p_links text[], p_source text, p_confidence numeric DEFAULT 0.7, p_evidence jsonb DEFAULT '{}'::jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_lemma text;
  v_n integer := coalesce(cardinality(p_parts), 0);
  v_built text := '';
  v_surfaces text[] := '{}';
  v_rank integer;
  v_existing record;
  v_existing_rank integer;
  v_existing_surfaces text[];
  v_analysis_id uuid;
  v_verified text[];
  i integer;
BEGIN
  v_rank := CASE p_source
    WHEN 'dictionary_split' THEN 1
    WHEN 'naob_sammensatt' THEN 2
    WHEN 'naob_annet_ledd' THEN 2
    ELSE NULL END;
  IF v_rank IS NULL THEN
    RAISE EXCEPTION USING errcode = '22023', message = 'COMPOUND_SOURCE_UNKNOWN';
  END IF;
  IF v_n < 2 OR coalesce(cardinality(p_links), 0) <> v_n - 1 THEN
    RAISE EXCEPTION USING errcode = '22023', message = 'COMPOUND_PARTS_INVALID';
  END IF;

  SELECT l.lemma INTO v_lemma FROM public.lexemes l WHERE l.id = p_lexeme_id;
  IF v_lemma IS NULL THEN
    RAISE EXCEPTION USING errcode = 'P0002', message = 'LEXEME_NOT_FOUND';
  END IF;

  FOR i IN 1..v_n LOOP
    IF btrim(coalesce(p_parts[i], '')) = '' OR p_parts[i] ~ '\\s' THEN
      RAISE EXCEPTION USING errcode = '22023', message = 'COMPOUND_PARTS_INVALID';
    END IF;
    IF i < v_n AND coalesce(p_links[i], '') NOT IN ('', 's', 'e') THEN
      RAISE EXCEPTION USING errcode = '22023', message = 'COMPOUND_LINK_INVALID';
    END IF;
    v_surfaces := v_surfaces || (lower(p_parts[i]) || CASE WHEN i < v_n THEN coalesce(p_links[i], '') ELSE '' END);
  END LOOP;
  v_built := array_to_string(v_surfaces, '');
  IF v_built <> lower(btrim(v_lemma)) THEN
    RAISE EXCEPTION USING errcode = '22023', message = 'COMPOUND_PARTS_DO_NOT_SPELL_LEMMA';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('d10_compound:' || p_lexeme_id::text, 0));

  SELECT a.id, a.notes, a.status INTO v_existing
  FROM public.lexeme_compound_analyses a
  WHERE a.compound_lexeme_id = p_lexeme_id AND a.analysis_type = 'compound'
  FOR UPDATE;

  IF FOUND THEN
    SELECT array_agg(lower(c.component_surface) || coalesce(c.linking_element_after, '')
                     ORDER BY c.component_position)
    INTO v_existing_surfaces
    FROM public.lexeme_compound_components c
    WHERE c.compound_analysis_id = v_existing.id;

    IF v_existing_surfaces = v_surfaces AND v_existing.status = 'source_verified' THEN
      DELETE FROM private.d10_compound_review_v1 r WHERE r.lexeme_id = p_lexeme_id;
      RETURN 'kept_same';
    END IF;

    v_existing_rank := CASE
      WHEN v_existing.notes = 'd10_compound_v1:dictionary_split' THEN 1
      WHEN v_existing.notes IN ('d10_compound_v1:naob_sammensatt', 'd10_compound_v1:naob_annet_ledd') THEN 2
      ELSE NULL END;
    IF v_existing_rank IS NULL OR v_rank < v_existing_rank THEN
      RETURN 'kept_existing';
    END IF;
    DELETE FROM public.lexeme_compound_analyses a WHERE a.id = v_existing.id;
    -- forms built from the old head are no longer valid; the job step
    -- publishes them again from the new head when it applies.
    DELETE FROM public.lexeme_compound_head_forms_v1 h WHERE h.lexeme_id = p_lexeme_id;
  END IF;

  INSERT INTO public.lexeme_compound_analyses (
    compound_lexeme_id, analysis_type, status, component_count,
    head_component_position, confidence, notes, source_excerpt
  ) VALUES (
    p_lexeme_id, 'compound', 'source_verified', v_n, v_n,
    least(greatest(coalesce(p_confidence, 0.7), 0), 1),
    'd10_compound_v1:' || p_source,
    left(coalesce(p_evidence->>'excerpt', p_evidence::text), 1000)
  ) RETURNING id INTO v_analysis_id;

  INSERT INTO public.lexeme_compound_components (
    compound_analysis_id, component_position, component_role, component_lexeme_id,
    component_surface, linking_element_after, is_head, metadata
  )
  SELECT v_analysis_id, g.pos,
    CASE WHEN g.pos = 1 THEN 'forledd' WHEN g.pos = v_n THEN 'etterledd' ELSE 'intermediate_component' END,
    public.d10_lexeme_for_lemma_v1(p_parts[g.pos]),
    lower(p_parts[g.pos]),
    CASE WHEN g.pos < v_n THEN nullif(p_links[g.pos], '') ELSE NULL END,
    g.pos = v_n,
    jsonb_build_object('source', p_source, 'written_by', 'd10_write_compound_analysis_v1',
                       'evidence', coalesce(p_evidence, '{}'::jsonb))
  FROM generate_series(1, v_n) AS g(pos);

  DELETE FROM private.d10_compound_review_v1 r WHERE r.lexeme_id = p_lexeme_id;

  -- Coloring of the existing canonical rows (same rule as the trigger).
  v_verified := public.d10_verified_compound_parts(p_lexeme_id, v_lemma);
  IF coalesce(cardinality(v_verified), 0) >= 2 THEN
    UPDATE public.lexeme_form_display_v2 f
    SET is_compound = true, compound_parts = v_verified, headword = f.lemma
    WHERE f.lexeme_id = p_lexeme_id;
    UPDATE public.lexeme_compound_head_forms_v1 h
    SET compound_parts = v_verified, updated_at = now()
    WHERE h.lexeme_id = p_lexeme_id;
  END IF;
  RETURN 'written';
END;
$function$
