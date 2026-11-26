-- 20261126160000_d10_pos_clones_all_pos_v2 = v1 (20261126150000, stopped: "clone gate anchor found 0 times") with the
-- line breaks of the anchors normalised: the live text is stripped of CR, the pasted file may carry CRLF inside the
-- multi-line anchor. Nothing of v1 was applied (one transaction).
-- C-1123-50 (26.11.2026, agreed): a word gets a card for EVERY part of speech its sources show (766 / 768: "nå" had a
-- verb and a noun card, never the adverb "now" - the main word).
-- The part-of-speech clones step (expand_multi_pos_occurrences_for_job; single word, word list, text without a
-- context signal) had two limits since October:
--   1) it cloned only noun / verb / adjective / determiner - an adverb, preposition, pronoun, conjunction,
--      interjection or numeral found in the sources was dropped;
--   2) it read the parts of speech only from the NAOB search page ("<lemma> verb|substantiv|adjektiv|adverb"); the
--      parts of speech every source already reports per check (evidence.found_pos: NAOB article headings and listing,
--      Lexin categories, Wiktionary, Ordbokene) were not used. ("determiner" was in the clone list but could never be
--      extracted.)
-- Now: public.extract_all_pos_from_source_evidence_v2 = the NAOB search-page reading with all Norwegian POS words
-- (lemma-anchored as before) + evidence.found_pos of every source; the clone step clones every base part of speech
-- of that list. Rule D1 is unchanged: a clone becomes a card only with a registered dictionary entry of ITS part of
-- speech (pos_match = 'match' and registered_entry, d10_promote_gray_pos_clones_v1) - an unconfirmed clone stays
-- without a card. A text with a context rule still makes no clones (R2 / R3).
-- Patched by the LIVE text with exact anchors (counts checked); the old extractor stays. Re-run = no-op.
-- Rollback: in d10_promote_gray_pos_clones_v1 remove the 3 lines marked C-1123-50; replace 'extract_all_pos_from_source_evidence_v2' by 'extract_all_pos_from_source_evidence' and the
-- part-of-speech list by ('noun', 'verb', 'adjective', 'determiner') in expand_multi_pos_occurrences_for_job.
BEGIN;

CREATE OR REPLACE FUNCTION public.extract_all_pos_from_source_evidence_v2(p_verification_evidence jsonb, p_lemma text)
RETURNS text[] LANGUAGE plpgsql STABLE SET search_path TO pg_catalog, public AS $f$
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
      IF v_preview ~ ('\m' || regexp_replace(v_lemma, '([.*+?^${}()|\[\]\\])', '\\\1', 'g') || '\s+' || v_words[v_i][1] || '\M')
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
$f$;

DO $patch$
DECLARE
  d text := replace(pg_get_functiondef('public.expand_multi_pos_occurrences_for_job(uuid)'::regprocedure), chr(13), '');
  x_old text := 'public.extract_all_pos_from_source_evidence(v_item.verification_evidence, v_item.normalized_lemma)';
  x_new text := 'public.extract_all_pos_from_source_evidence_v2(v_item.verification_evidence, v_item.normalized_lemma) /* C-1123-50 */';
  l_split_old text := $a$where p in ('noun', 'verb', 'adjective', 'determiner'));$a$;
  l_split_new text := $a$where p in ('noun', 'verb', 'adjective', 'adverb', 'preposition', 'pronoun', 'determiner', 'conjunction', 'subjunction', 'interjection', 'numeral'));$a$;
  l_loop_old text := $a$if v_target_pos not in ('noun', 'verb', 'adjective', 'determiner') then$a$;
  l_loop_new text := $a$if v_target_pos not in ('noun', 'verb', 'adjective', 'adverb', 'preposition', 'pronoun', 'determiner', 'conjunction', 'subjunction', 'interjection', 'numeral') then$a$;
  n integer;
BEGIN
  IF position('C-1123-50' IN d) > 0 THEN RAISE NOTICE 'C-1123-50: already patched'; RETURN; END IF;
  n := (length(d) - length(replace(d, x_old, ''))) / length(x_old);
  IF n <> 1 THEN RAISE EXCEPTION 'C-1123-50: extractor call found % times (expected 1) - nothing changed', n; END IF;
  n := (length(d) - length(replace(d, l_split_old, ''))) / length(l_split_old);
  IF n <> 1 THEN RAISE EXCEPTION 'C-1123-50: split list found % times (expected 1) - nothing changed', n; END IF;
  n := (length(d) - length(replace(d, l_loop_old, ''))) / length(l_loop_old);
  IF n <> 1 THEN RAISE EXCEPTION 'C-1123-50: clone list found % times (expected 1) - nothing changed', n; END IF;
  EXECUTE replace(replace(replace(d, x_old, x_new), l_split_old, l_split_new), l_loop_old, l_loop_new);
  RAISE NOTICE 'C-1123-50: clones for every part of speech the sources show';
END
$patch$;

-- D1 kept exact for the new parts of speech: on the Ordbokene token path the articles are filtered by part of speech
-- (verb / noun / adjective / determiner); for another part of speech the check takes the legacy path, which finds ANY
-- article of the word and still reports pos_match 'match'. So for a clone of another part of speech Ordbokene does
-- not confirm it; NAOB (article heading) or Lexin (category) must. Only the NEW-card gate of a clone changes; the
-- level of existing cards is untouched.
DO $gate$
DECLARE
  d text := replace(pg_get_functiondef('public.d10_promote_gray_pos_clones_v1(uuid)'::regprocedure), chr(13), '');
  g_old text := $a$        -- d10_gray_clone_pos_evidence_v2: only a registered entry of this part of speech
        and coalesce(sc.registered_entry::text, '') = 'true'
    ) then$a$;
  g_new text := $a$        -- d10_gray_clone_pos_evidence_v2: only a registered entry of this part of speech
        and coalesce(sc.registered_entry::text, '') = 'true'
        -- C-1123-50: Ordbokene confirms a part of speech only where its lookup filters by it
        and not (sc.source = 'Ordbokene'
                 and coalesce(private.d10_base_pos_v1(v_item.pos), '') not in ('noun', 'verb', 'adjective', 'determiner'))
    ) then$a$;
  n integer;
BEGIN
  -- the anchors are compared without CR (the live text above is stripped of CR as well)
  g_old := replace(g_old, chr(13), ''); g_new := replace(g_new, chr(13), '');
  IF position('C-1123-50' IN d) > 0 THEN RAISE NOTICE 'C-1123-50: clone gate already patched'; RETURN; END IF;
  n := (length(d) - length(replace(d, g_old, ''))) / length(g_old);
  IF n <> 1 THEN RAISE EXCEPTION 'C-1123-50: clone gate anchor found % times (expected 1) - nothing changed', n; END IF;
  EXECUTE replace(d, g_old, g_new);
  RAISE NOTICE 'C-1123-50: clone gate - Ordbokene confirms only the parts of speech it filters by';
END
$gate$;

COMMIT;
