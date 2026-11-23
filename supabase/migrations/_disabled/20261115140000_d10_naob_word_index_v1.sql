-- 20261115140000_d10_naob_word_index_v1  (C-1115-06, decided 15.11.2026)
-- NAOB for single words, together with the adapter change in verification/adapters/naob.ts (deploy lexical-worker):
--  * stars: a word's line in NAOB's own index (headword + the card's part of speech; evidence.raw_preview.
--    naob_index_entry) whose article was not opened or not confirmed = registered record (4). Own article = 5 only
--    when the article itself was opened and its headword and part of speech are the card's (registered_entry).
--  * a NAOB check whose article could not be opened (raw_preview.article_fetch_failed) counts as incomplete:
--    the card is not lowered after such a check (rule C-1113-21).
-- Existing evidence has neither field: no stored rating changes, nothing to recompute.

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
    if (s ->> 'found') is distinct from 'true' then continue; end if;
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
        else
          v_kind := 'article_pos_unknown';
        end if;
      end if;
      k_ord := v_kind;

    elsif v_src = 'NAOB' then
      if not v_word then
        -- a registered "uttrykk" of the head word's article; an exact phrase on a page is only a mention
        if v_reg then v_kind := 'record'; end if;
      elsif v_pm = 'mismatch' then v_kind := 'other_pos';
      elsif v_pm = 'match' then
        -- the word's own article; a search listing is only a mention
        if v_reg or v_basis = 'naob_article_heading' then v_kind := 'article';
        -- C-1115-06: the word's line in NAOB's own index (headword + this part of speech), article not opened or
        -- not confirmed = registered record (4); the line does not show which article belongs to the card
        elsif coalesce(s -> 'evidence' -> 'raw_preview' ->> 'naob_index_entry', '') = 'true' then v_kind := 'record';
        end if;
      elsif v_pm = 'unknown' then null;
      -- C-1114-17: an older check never compared the part of speech: an article, part of speech not confirmed (3)
      elsif v_reg then v_kind := 'article_pos_unknown';
      end if;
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
    'note', case when v_stars >= 3 and k_ord not in ('article', 'record') then 'no_ordbokene_article' end);
end;
$function$;

CREATE OR REPLACE FUNCTION private.d10_item_checks_complete_v1(p_item_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1113-21: every source answered for this item: the 5 checks exist and each ended done / partial, without an
  -- error answer (quality 'error') and without the Ordbøkene search fallback (lookup_fallback = search unavailable)
  SELECT count(DISTINCT sc.source) >= 5
     AND bool_and(sc.status IN ('done', 'partial')
                  AND coalesce(sc.quality, '') <> 'error'
                  AND coalesce(sc.evidence->>'lookup_fallback', '') = ''
                  -- C-1115-06: NAOB listed the word but its article could not be opened = incomplete
                  AND coalesce(sc.evidence->'raw_preview'->>'article_fetch_failed', '') = '')
  FROM public.lexeme_source_checks sc
  WHERE sc.item_id = p_item_id
    AND sc.source IN ('Ordbokene', 'NAOB', 'Lexin', 'Språkrådet', 'Wiktionary');
$function$;
