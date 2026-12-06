-- live definition (pg_get_functiondef), overloads: 1

-- args: p_verification_evidence jsonb, p_lemma text
CREATE OR REPLACE FUNCTION public.extract_pos_from_source_evidence(p_verification_evidence jsonb, p_lemma text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
AS $function$
DECLARE
  v_lemma text := lower(btrim(p_lemma));
  v_source jsonb;
  v_preview text;
  v_positions text[];
BEGIN
  IF p_verification_evidence IS NULL OR coalesce(v_lemma, '') = '' THEN RETURN NULL; END IF;
  v_source := p_verification_evidence->'Ordbokene';
  IF v_source->>'status' = 'done'
    AND v_source->>'found' = 'true'
    AND v_source->>'registered_entry' = 'true'
    AND v_source->'evidence'->'raw_preview'->>'dictionary_code' = 'bm'
    AND lower(btrim(v_source->'evidence'->>'canonical_query')) = v_lemma
    AND jsonb_typeof(v_source->'evidence'->'raw_preview'->'article_ids') = 'array'
    AND v_source->'evidence'->'raw_preview'->'article_ids' <> '[]'::jsonb
    AND v_source->'evidence'->'raw_preview'->>'pos' IN ('noun','verb','adjective','adverb','determiner')
  THEN RETURN v_source->'evidence'->'raw_preview'->>'pos'; END IF;

  -- Search pages suggest separate candidates; they never select a single POS.
  -- Flat Lexin previews may mix entry IDs and are not used for POS admission.
  v_source := p_verification_evidence->'NAOB';
  IF v_source->>'status' IS DISTINCT FROM 'done'
    OR v_source->>'found' IS DISTINCT FROM 'true'
    OR v_source->>'registered_entry' IS DISTINCT FROM 'true'
    OR lower(btrim(v_source->'evidence'->>'canonical_query')) IS DISTINCT FROM v_lemma
  THEN RETURN NULL; END IF;
  v_preview := lower(coalesce(v_source->'evidence'->>'raw_preview',v_source->>'raw_preview'));
  v_preview := regexp_replace(replace(v_preview, chr(160), ' '), '&nbsp;|&#0*160;|&#x0*a0;', ' ', 'g');
  SELECT array_agg(DISTINCT CASE m[2]
    WHEN 'substantiv' THEN 'noun' WHEN 'adjektiv' THEN 'adjective' ELSE m[2] END)
  INTO v_positions
  FROM regexp_matches(v_preview,
    '([[:alpha:]æøå][[:alpha:]æøå-]*)[[:space:]]+(verb|substantiv|adjektiv|adverb)\\M', 'g') AS m
  WHERE m[1] = v_lemma;
  IF cardinality(v_positions) = 1 THEN RETURN v_positions[1]; END IF;
  RETURN NULL;
END;
$function$
