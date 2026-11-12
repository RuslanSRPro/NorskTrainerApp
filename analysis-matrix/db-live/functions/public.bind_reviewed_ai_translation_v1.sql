-- live definition (pg_get_functiondef), overloads: 

-- args: p_translation_id uuid, p_lexeme_id uuid, p_lemma text, p_pos text, p_language_code text, p_value text, p_article_id text, p_evidence jsonb
CREATE OR REPLACE FUNCTION public.bind_reviewed_ai_translation_v1(p_translation_id uuid, p_lexeme_id uuid, p_lemma text, p_pos text, p_language_code text, p_value text, p_article_id text, p_evidence jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  l public.lexemes%rowtype;
  t public.entity_translations%rowtype;
  current_snapshot uuid;
  b jsonb := p_evidence->'content_binding';
  r jsonb := p_evidence->'review';
  s jsonb := p_evidence->'source';
  c jsonb := p_evidence->'review'->'approved_proposal'->'context';
  field text := CASE p_language_code WHEN 'uk' THEN 'translation_ua' WHEN 'en' THEN 'translation_en' END;
BEGIN
  IF p_translation_id IS NULL OR p_lexeme_id IS NULL OR field IS NULL
     OR nullif(btrim(p_value),'') IS NULL OR p_article_id !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'AI_BINDING_INPUT_INVALID';
  END IF;
  IF NOT coalesce(
    p_evidence->>'version' = 'd10_ai_pos_sense_v3'
    AND p_evidence->>'status' = 'ai_reviewed'
    AND p_evidence->'source_verified' = 'false'::jsonb
    AND b->>'version' = 'd10_ai_review_binding_v1' AND b->>'kind' = 'translation'
    AND b->>'lexeme_id' = p_lexeme_id::text AND b->>'language_code' = p_language_code
    AND b->>'value' = btrim(p_value) AND b->>'lemma' = p_lemma AND b->>'pos' = p_pos
    AND b->>'dictionary' = 'bm' AND b->>'article_id' = p_article_id
    AND r->>'version' = 'd10_ai_pos_sense_v3' AND r->>'status' = 'accepted'
    AND r->>'provider' IN ('gemini', 'openai') AND nullif(btrim(r->>'model'),'') IS NOT NULL
    AND nullif(btrim(r->>'reason'),'') IS NOT NULL
    AND nullif(r->>'reviewed_at','') IS NOT NULL
    AND s->>'provider' = 'Ordbokene' AND s->>'dictionary' = 'bm'
    AND s->>'article_id' = p_article_id AND s->>'lemma' = p_lemma AND s->>'pos' = p_pos
    AND c->>'dictionary' = 'bm' AND c->>'article_id' = p_article_id
    AND c->>'lemma' = p_lemma AND c->>'pos' = p_pos
    AND jsonb_typeof(c->'definitions') = 'array' AND c->'definitions' <> '[]'::jsonb
    AND c->'definitions' = s->'definitions' AND c->'examples' = s->'examples'
    AND coalesce(c->'translation_constraints','[]'::jsonb) = coalesce(s->'translation_constraints','[]'::jsonb)
    AND r->'approved_proposal'->'missing' @> jsonb_build_array(field)
    AND r->'approved_proposal'->'answer'->field = jsonb_build_array(btrim(p_value)), false) THEN
    RAISE EXCEPTION 'AI_BINDING_PROOF_INVALID';
  END IF;
  PERFORM (r->>'reviewed_at')::timestamptz;
  SELECT * INTO l FROM public.lexemes WHERE id=p_lexeme_id FOR SHARE;
  IF NOT FOUND OR l.lemma IS DISTINCT FROM p_lemma OR l.pos IS DISTINCT FROM p_pos THEN
    RAISE EXCEPTION 'AI_BINDING_LEXEME_CHANGED';
  END IF;
  SELECT ms.id INTO current_snapshot
  FROM private.authoritative_morphology_snapshots_v2 ms
  WHERE ms.lexeme_id=l.id AND ms.is_active AND ms.is_complete AND ms.state='ready'
    AND ms.requested_pos=l.pos AND ms.normalized_query=lower(btrim(l.lemma))
    AND 'bm'=any(ms.dictionaries) AND p_article_id::bigint=any(ms.source_article_ids)
    AND ms.finalized_at IS NOT NULL AND ms.superseded_at IS NULL
    AND ms.expected_article_count > 0 AND ms.fetched_article_count=ms.expected_article_count
  FOR SHARE;
  IF current_snapshot IS NULL THEN RAISE EXCEPTION 'AI_BINDING_ARTICLE_CHANGED'; END IF;
  SELECT * INTO t FROM public.entity_translations WHERE id=p_translation_id FOR UPDATE;
  IF NOT FOUND OR t.lexeme_id IS DISTINCT FROM p_lexeme_id OR t.expression_id IS NOT NULL
    OR t.source IS DISTINCT FROM 'ai_fallback' OR t.source_pos IS DISTINCT FROM p_pos
    OR t.language_code IS DISTINCT FROM p_language_code OR t.translation_type IS DISTINCT FROM 'primary'
    OR t.translation_rank IS DISTINCT FROM 1 OR btrim(t.translation) IS DISTINCT FROM btrim(p_value)
    OR (nullif(t.canonical_translation,'') IS NOT NULL AND btrim(t.canonical_translation) IS DISTINCT FROM btrim(p_value))
    OR coalesce(t.canonicalization_metadata->>'status','')='needs_review' THEN
    RAISE EXCEPTION 'AI_BINDING_TRANSLATION_CHANGED';
  END IF;
  UPDATE public.entity_translations
  SET enrichment_evidence=p_evidence, updated_at=now()
  WHERE id=t.id;
  RETURN t.id;
END;
$function$
