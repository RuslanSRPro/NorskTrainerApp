-- 20261114220000_d10_stars_scale_v2  (C-1114-16, decided 14.11.2026)
-- Stars by the KIND of evidence, the best one wins, no mixing of sources (decided 14.11):
--   5 = own article: Ordbøkene article; NAOB article of a word (part of speech confirmed);
--   4 = registered record: Ordbøkene sub-article / whole unit in a structured article; NAOB "uttrykk" of an expression;
--   3 = learner dictionary entry (Lexin, Wiktionary) - as before; an Ordbøkene article whose part of speech is unknown;
--   2 = only a mention (found in the text / an example / a search page of any source; Språkrådet is always a mention);
--   1 = nothing.
-- Was: NAOB alone = 3, NAOB + Lexin / Wiktionary = 4; a NAOB "exact phrase on a page" (the adapter says "not
-- registered entry") and a NAOB search listing counted as an article.
-- The answer keeps the old per-source fields for the current app build (ordbokene / naob / lexin / wiktionary /
-- sprakradet, old values) and adds "sources": what each source really gave
-- (article | record | learner_entry | mention | other_pos | article_pos_unknown | none) and "scale": "v2".
-- Promotion (which item becomes a card) is not changed. All stored stars are recomputed once at the end.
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
      elsif v_whole and v_oq = 'structured_entry_match' then v_kind := 'record';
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
        if v_reg or v_basis = 'naob_article_heading' then v_kind := 'article'; end if;
      elsif v_pm = 'unknown' then null;
      elsif v_reg then v_kind := 'article';               -- older check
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
    when 'learner_entry' in (k_lexin, k_wikt) or k_ord = 'article_pos_unknown' then 3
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
                 when k_naob in ('mention', 'other_pos') then k_naob else 'none' end,
    'lexin', case when k_lexin = 'learner_entry' then 'entry'
                  when k_lexin in ('mention', 'other_pos') then k_lexin else 'none' end,
    'wiktionary', case when k_wikt = 'learner_entry' then 'entry'
                       when k_wikt in ('mention', 'other_pos') then k_wikt else 'none' end,
    'sprakradet', k_sprak,
    'note', case when v_stars >= 3 and k_ord not in ('article', 'record') then 'no_ordbokene_article' end);
end;
$function$;

-- one pass: every stored rating is recomputed with the new scale (only changed rows are written)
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
