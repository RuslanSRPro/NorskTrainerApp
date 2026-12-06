-- live definition (pg_get_functiondef), overloads: 1

-- args: p_verification_evidence jsonb, p_lemma text
CREATE OR REPLACE FUNCTION public.extract_all_pos_from_source_evidence_v2(p_verification_evidence jsonb, p_lemma text)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_lemma text := lower(btrim(coalesce(p_lemma, '')));
  v_preview text;
  v_found text[] := array[]::text[];
  v_allowed constant text[] := array['noun', 'verb', 'adjective', 'adverb', 'preposition', 'pronoun', 'determiner',
                                     'conjunction', 'subjunction', 'interjection', 'numeral'];
  v_words constant text[][] := array[['verb', 'verb'], ['substantiv', 'noun'], ['adjektiv', 'adjective'],
    ['adverb', 'adverb'], ['preposisjon', 'preposition'], ['pronomen', 'pronoun'], ['determinativ', 'determiner'],
    ['konjunksjon', 'conjunction'], ['subjunksjon', 'subjunction'], ['interjeksjon', 'interjection'],
    ['tallord', 'numeral']];
  v_i integer;
  v_src text;
  v_p text;
BEGIN
  IF p_verification_evidence IS NULL OR v_lemma = '' THEN RETURN v_found; END IF;
  -- 1) NAOB search page, lemma-anchored ("<lemma> <POS word>", the "blå" / "bla" fix of 11.08 kept)
  v_preview := lower(coalesce(p_verification_evidence -> 'NAOB' -> 'evidence' ->> 'raw_preview',
                              p_verification_evidence -> 'NAOB' ->> 'raw_preview'));
  IF v_preview IS NOT NULL THEN
    FOR v_i IN 1 .. array_length(v_words, 1) LOOP
      IF v_preview ~ ('\\m' || regexp_replace(v_lemma, '([.*+?^${}()|\\[\\]\\\\])', '\\\\\\1', 'g') || '\\s+' || v_words[v_i][1] || '\\M')
         AND NOT (v_words[v_i][2] = ANY (v_found)) THEN
        v_found := array_append(v_found, v_words[v_i][2]);
      END IF;
    END LOOP;
  END IF;
  -- 2) the parts of speech each source reported for this check (evidence.found_pos, base names)
  FOR v_src IN SELECT jsonb_object_keys(p_verification_evidence) LOOP
    FOR v_p IN
      SELECT lower(x) FROM jsonb_array_elements_text(
        CASE WHEN jsonb_typeof(p_verification_evidence -> v_src -> 'evidence' -> 'found_pos') = 'array'
             THEN p_verification_evidence -> v_src -> 'evidence' -> 'found_pos'
             WHEN jsonb_typeof(p_verification_evidence -> v_src -> 'found_pos') = 'array'
             THEN p_verification_evidence -> v_src -> 'found_pos'
             ELSE '[]'::jsonb END) x
    LOOP
      IF v_p = ANY (v_allowed) AND NOT (v_p = ANY (v_found)) THEN v_found := array_append(v_found, v_p); END IF;
    END LOOP;
  END LOOP;
  RETURN v_found;
END
$function$
