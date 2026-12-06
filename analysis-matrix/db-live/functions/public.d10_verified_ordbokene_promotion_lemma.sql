-- live definition (pg_get_functiondef), overloads: 1

-- args: p_verification_evidence jsonb, p_normalized_lemma text, p_effective_pos text
CREATE OR REPLACE FUNCTION public.d10_verified_ordbokene_promotion_lemma(p_verification_evidence jsonb, p_normalized_lemma text, p_effective_pos text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
AS $function$
DECLARE
  v_source jsonb := p_verification_evidence->'Ordbokene';
  v_raw jsonb := v_source->'evidence'->'raw_preview';
  v_candidate text := lower(btrim(v_raw->>'canonical_lemma'));
  v_surface text := lower(btrim(p_normalized_lemma));
BEGIN
  IF coalesce(v_surface, '') = '' THEN
    RETURN NULL;
  END IF;

  IF v_source->>'status' = 'done'
    AND v_source->>'found' = 'true'
    AND v_source->>'registered_entry' = 'true'
    AND v_raw->>'dictionary_code' = 'bm'
    AND v_raw->>'lookup_scope' = 'i'
    AND v_raw->>'pos' = p_effective_pos
    AND jsonb_typeof(v_raw->'article_ids') = 'array'
    AND jsonb_array_length(v_raw->'article_ids') = 1
    AND coalesce(v_candidate, '') <> ''
    AND v_candidate <> v_surface
    AND lower(btrim(v_source->'evidence'->>'canonical_query')) = v_surface
    AND lower(btrim(v_raw->>'matched_form')) = v_surface
    AND coalesce(v_raw->>'matched_form_key', '') <> ''
  THEN
    RETURN v_candidate;
  END IF;

  RETURN v_surface;
END;
$function$
