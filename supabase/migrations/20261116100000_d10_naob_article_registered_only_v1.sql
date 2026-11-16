-- 20261116100000_d10_naob_article_registered_only_v1  (C-1116-01, 16.11.2026; after 20261115180000)
-- Found on lyse (16.11, query 569): erklære got 5 stars from NAOB with the label of the older path ("exact phrase on
-- search page; not registered entry"): the rating counted a NAOB word as an article when pos_basis was
-- naob_article_heading, which the older path sets from a heading found by a text pattern, without opening and
-- confirming the article. Rule (15.11): 5 only for an article that was opened and whose headword and part of speech
-- were confirmed (registered_entry). Only that branch changes; all stored ratings are recomputed.
-- Together with verification/adapters/naob.ts + _shared/d10-naob-forms.ts (deploy lexical-worker and the workers
-- that use the NAOB listing parser).

CREATE OR REPLACE FUNCTION public.d10_verification_rating_v1(p_evidence jsonb, p_pos text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare
  v_word boolean;
  v_card_pos text;
  v_src text;
  s jsonb;
  v_reg boolean; v_whole boolean; v_usage boolean;
  v_oq text; v_pm text; v_basis text; v_rp_pos text;
  v_kind text;
  v_incomplete text[] := array[]::text[];  -- C-1115-07: sources whose fresh check was incomplete (evidence kept)
  k_ord text := 'none'; k_naob text := 'none'; k_lexin text := 'none'; k_wikt text := 'none'; k_sprak text := 'none';
  v_stars int;
begin
  v_card_pos := private.d10_base_pos_v1(p_pos);
  v_word := coalesce(lower(btrim(p_pos)), '') not in ('', 'expression', 'unknown')
            and lower(btrim(p_pos)) not like 'expression%';

  if p_evidence is null or jsonb_typeof(p_evidence) <> 'object' then
    return jsonb_build_object('version', 'd10_stars_v1', 'scale', 'v2', 'stars', 1, 'kind',
      case when v_word then 'word' else 'expression' end, 'basis', 'no_evidence');
  end if;

  foreach v_src in array array['Ordbokene', 'NAOB', 'Lexin', 'Wiktionary', 'Språkrådet'] loop
    s := p_evidence -> v_src;
    if s is null or jsonb_typeof(s) <> 'object' then continue; end if;
    -- C-1115-07: the last confirmed evidence kept by d10_keep_confirmed_evidence_v1 after an incomplete fresh check
    if s ? 'fresh_check' or coalesce(s -> 'evidence' -> 'raw_preview' ->> 'lookup_fallback', '') <> '' then
      v_incomplete := v_incomplete || v_src;
    end if;
    if (s ->> 'found') is distinct from 'true' then continue; end if;
    -- C-1115-07 (rule of 15.11.2026): a partial match (single words or components of an expression) does not confirm
    -- the unit and gives no stars
    if (s ->> 'component_match') = 'true'
       and (s ->> 'registered_entry') is distinct from 'true'
       and (s ->> 'whole_unit_match') is distinct from 'true'
       and (s ->> 'usage_match') is distinct from 'true' then
      continue;
    end if;
    v_reg   := (s ->> 'registered_entry') = 'true';
    v_whole := (s ->> 'whole_unit_match') = 'true';
    v_usage := (s ->> 'usage_match') = 'true';
    v_oq    := coalesce(s -> 'evidence' ->> 'original_quality', s ->> 'quality');
    v_pm    := s -> 'evidence' ->> 'pos_match';          -- null: older check
    v_basis := s -> 'evidence' ->> 'pos_basis';
    v_rp_pos := s -> 'evidence' -> 'raw_preview' ->> 'pos';
    v_kind := 'mention';                                  -- found, nothing stronger

    if v_src = 'Språkrådet' then
      k_sprak := 'mention';
      continue;

    elsif v_src = 'Ordbokene' then
      if v_reg and v_oq = 'registered_entry' then v_kind := 'article';
      elsif v_whole and v_oq = 'structured_entry_match' then
        -- C-1114-17: an expression with its OWN registered Ordbøkene sub-article (own article id, written by the
        -- promotion as "verified expression sub-article") is an article (5); a unit inside another article = record (4)
        v_kind := case when not v_word and coalesce(s ->> 'article_id', s -> 'evidence' ->> 'article_id', '') <> ''
                       then 'article' else 'record' end;
      end if;
      if v_kind in ('article', 'record') and v_word then
        if v_pm = 'mismatch'
           or (v_rp_pos is not null and private.d10_base_pos_v1(v_rp_pos) is distinct from v_card_pos) then
          v_kind := 'other_pos';
        elsif v_pm = 'match' or (v_rp_pos is not null and private.d10_base_pos_v1(v_rp_pos) = v_card_pos) then
          null;
        elsif v_pm = 'unknown' then
          -- C-1115-11: a fresh check could not determine the article's part of speech = candidate, no stars
          v_kind := 'candidate';
        else
          -- older check, part of speech never compared (transitional, removed by the re-run of the base)
          v_kind := 'article_pos_unknown';
        end if;
      end if;
      -- C-1115-08: an exact search suggestion only = candidate, no stars
      if v_kind = 'mention' and v_oq = 'search_page_match' then v_kind := 'candidate'; end if;
      k_ord := v_kind;

    elsif v_src = 'NAOB' then
      if not v_word then
        -- a registered "uttrykk" of the head word's article; an exact phrase on a page is only a mention
        if v_reg then v_kind := 'record'; end if;
      elsif v_pm = 'mismatch' then v_kind := 'other_pos';
      elsif v_pm = 'match' then
        -- the word's own article; a search listing is only a mention
        -- C-1116-01: own article only when it was opened and confirmed (registered_entry); a part of speech read from a
        -- heading by the older path (pos_basis naob_article_heading without the article confirmed) is not enough
        if v_reg then v_kind := 'article'; end if;
      -- C-1115-11: article of this headword, part of speech not determined = candidate, no stars
      elsif v_pm = 'unknown' then
        if v_reg then v_kind := 'candidate'; end if;
      -- C-1114-17: an older check never compared the part of speech: an article, part of speech not confirmed (3)
      elsif v_reg then v_kind := 'article_pos_unknown';
      end if;
      -- C-1115-08: a hit on the NAOB search page only = candidate, no stars
      if v_kind = 'mention' and v_oq = 'search_page_match' then v_kind := 'candidate'; end if;
      k_naob := v_kind;

    elsif v_src = 'Lexin' then
      if not v_word then
        if v_reg or v_usage then v_kind := 'learner_entry'; end if;
      elsif v_pm = 'mismatch' then v_kind := 'other_pos';
      elsif v_pm = 'match' then v_kind := 'learner_entry';
      elsif v_pm = 'unknown' then null;
      elsif v_reg or v_usage then v_kind := 'learner_entry';
      end if;
      k_lexin := v_kind;

    elsif v_src = 'Wiktionary' then
      if not v_word then
        if v_oq in ('registered_entry', 'exact_expression_match') then v_kind := 'learner_entry'; end if;
      elsif v_pm = 'mismatch' then v_kind := 'other_pos';
      elsif v_pm = 'match' then
        if v_reg or v_oq = 'exact_expression_match' then v_kind := 'learner_entry'; end if;
      elsif v_pm = 'unknown' then null;
      elsif v_reg then v_kind := 'learner_entry';
      end if;
      k_wikt := v_kind;
    end if;
  end loop;

  v_stars := case
    when 'article' in (k_ord, k_naob) then 5
    when 'record' in (k_ord, k_naob) then 4
    when 'learner_entry' in (k_lexin, k_wikt) or 'article_pos_unknown' in (k_ord, k_naob) then 3
    when 'mention' in (k_ord, k_naob, k_lexin, k_wikt, k_sprak) then 2
    else 1 end;

  return jsonb_build_object(
    'version', 'd10_stars_v1', 'scale', 'v2',
    'stars', v_stars,
    'kind', case when v_word then 'word' else 'expression' end,
    'card_pos', v_card_pos,
    -- what each source really gave
    'sources', jsonb_build_object('ordbokene', k_ord, 'naob', k_naob, 'lexin', k_lexin,
      'wiktionary', k_wikt, 'sprakradet', k_sprak),
    -- the old fields and values, for the app build that does not read "sources" yet
    'ordbokene', case when k_ord in ('article', 'record') then 'article'
                      when k_ord in ('article_pos_unknown', 'other_pos') then k_ord else 'none' end,
    'naob', case when k_naob in ('article', 'record') then 'article'
                 when k_naob in ('mention', 'other_pos', 'article_pos_unknown') then k_naob else 'none' end,
    'lexin', case when k_lexin = 'learner_entry' then 'entry'
                  when k_lexin in ('mention', 'other_pos') then k_lexin else 'none' end,
    'wiktionary', case when k_wikt = 'learner_entry' then 'entry'
                       when k_wikt in ('mention', 'other_pos') then k_wikt else 'none' end,
    'sprakradet', k_sprak,
    'note', case when v_stars >= 3 and k_ord not in ('article', 'record') then 'no_ordbokene_article' end,
    -- C-1115-07: the level is the last confirmed one; the fresh check of these sources was incomplete
    'fresh_incomplete', case when cardinality(v_incomplete) > 0 then to_jsonb(v_incomplete) end);
end;
$function$;

-- one pass: every stored rating is recomputed (only changed rows are written)
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT l.id, l.verification_evidence, l.pos FROM public.lexemes l LOOP
    PERFORM private.d10_stars_upsert_v1('lexeme', r.id, r.verification_evidence, r.pos);
  END LOOP;
  FOR r IN SELECT e.id, e.verification_evidence FROM public.expression_catalog e LOOP
    PERFORM private.d10_stars_upsert_v1('expression', r.id, r.verification_evidence, 'expression');
  END LOOP;
END $$;
