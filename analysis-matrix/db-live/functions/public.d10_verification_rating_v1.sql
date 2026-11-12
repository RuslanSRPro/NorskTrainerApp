-- live definition (pg_get_functiondef), overloads: 

-- args: p_evidence jsonb, p_pos text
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
  v_found boolean; v_reg boolean; v_whole boolean; v_usage boolean; v_comp boolean;
  v_oq text; v_pm text; v_basis text; v_rp_pos text;
  v_ord text := 'none'; v_ord_stars int := 0; v_sprak text := 'none';
  v_naob text := 'none'; v_lexin text := 'none'; v_wikt text := 'none';
  v_mention boolean := false;
  v_a boolean; v_b boolean; v_stars int;
begin
  v_card_pos := private.d10_base_pos_v1(p_pos);
  v_word := coalesce(lower(btrim(p_pos)), '') not in ('', 'expression', 'unknown')
            and lower(btrim(p_pos)) not like 'expression%';

  if p_evidence is null or jsonb_typeof(p_evidence) <> 'object' then
    return jsonb_build_object('version', 'd10_stars_v1', 'stars', 1, 'kind',
      case when v_word then 'word' else 'expression' end, 'basis', 'no_evidence');
  end if;

  foreach v_src in array array['Ordbokene', 'NAOB', 'Lexin', 'Wiktionary', 'Språkrådet'] loop
    s := p_evidence -> v_src;
    if s is null or jsonb_typeof(s) <> 'object' then continue; end if;
    v_found := (s ->> 'found') = 'true';
    if not v_found then continue; end if;
    v_reg   := (s ->> 'registered_entry') = 'true';
    v_whole := (s ->> 'whole_unit_match') = 'true';
    v_usage := (s ->> 'usage_match') = 'true';
    v_comp  := (s ->> 'component_match') = 'true';
    v_oq    := coalesce(s -> 'evidence' ->> 'original_quality', s ->> 'quality');
    v_pm    := s -> 'evidence' ->> 'pos_match';          -- null: older check
    v_basis := s -> 'evidence' ->> 'pos_basis';
    v_rp_pos := s -> 'evidence' -> 'raw_preview' ->> 'pos';

    if v_src = 'Språkrådet' then
      -- a mention only, for words and expressions
      v_sprak := 'mention'; v_mention := true;
      continue;
    end if;

    if v_comp or v_oq in ('component_match', 'search_page_match') then v_mention := true; end if;

    if v_src = 'Ordbokene' then
      if v_reg and v_oq = 'registered_entry' then v_ord_stars := 5;
      elsif v_whole and v_oq = 'structured_entry_match' then v_ord_stars := 4;
      end if;
      if v_ord_stars > 0 then
        if not v_word then
          v_ord := 'article';
        elsif v_pm = 'mismatch'
           or (v_rp_pos is not null and private.d10_base_pos_v1(v_rp_pos) is distinct from v_card_pos) then
          v_ord := 'other_pos'; v_ord_stars := 0;
        elsif v_pm = 'match' or (v_rp_pos is not null and private.d10_base_pos_v1(v_rp_pos) = v_card_pos) then
          v_ord := 'article';
        else
          v_ord := 'article_pos_unknown'; v_ord_stars := 0;
        end if;
      end if;

    elsif v_src = 'NAOB' then
      if not v_word then
        v_naob := case when v_whole and v_oq in ('registered_entry', 'exact_expression_match') then 'article' else 'mention' end;
      elsif v_pm = 'mismatch' then v_naob := 'other_pos';
      elsif v_pm = 'match' then
        v_naob := case when v_reg or v_basis in ('naob_article_heading', 'naob_search_listing') then 'article' else 'mention' end;
      elsif v_pm = 'unknown' then v_naob := 'mention';
      else v_naob := case when v_reg then 'article' else 'mention' end;   -- older check
      end if;

    elsif v_src = 'Lexin' then
      if not v_word then
        v_lexin := case when v_reg or v_usage then 'entry' else 'mention' end;
      elsif v_pm = 'mismatch' then v_lexin := 'other_pos';
      elsif v_pm = 'match' then v_lexin := 'entry';
      elsif v_pm = 'unknown' then v_lexin := 'mention';
      else v_lexin := case when v_reg or v_usage then 'entry' else 'mention' end;
      end if;

    elsif v_src = 'Wiktionary' then
      if not v_word then
        v_wikt := case when v_oq in ('registered_entry', 'exact_expression_match') then 'entry' else 'mention' end;
      elsif v_pm = 'mismatch' then v_wikt := 'other_pos';
      elsif v_pm = 'match' then
        v_wikt := case when v_reg or v_oq = 'exact_expression_match' then 'entry' else 'mention' end;
      elsif v_pm = 'unknown' then v_wikt := 'mention';
      else v_wikt := case when v_reg then 'entry' else 'mention' end;
      end if;
    end if;
  end loop;

  v_a := v_naob = 'article' or v_ord = 'article_pos_unknown';
  v_b := v_lexin = 'entry' or v_wikt = 'entry';
  v_mention := v_mention or 'mention' in (v_naob, v_lexin, v_wikt);
  v_stars := case
    when v_ord = 'article' then v_ord_stars
    when v_a and v_b then 4
    when v_a or v_b then 3
    when v_mention then 2
    else 1 end;

  return jsonb_build_object(
    'version', 'd10_stars_v1',
    'stars', v_stars,
    'kind', case when v_word then 'word' else 'expression' end,
    'card_pos', v_card_pos,
    'ordbokene', v_ord, 'naob', v_naob, 'lexin', v_lexin, 'wiktionary', v_wikt,
    'sprakradet', v_sprak,
    'note', case when v_stars in (3, 4) and v_ord <> 'article' then 'no_ordbokene_article' end);
end;
$function$
