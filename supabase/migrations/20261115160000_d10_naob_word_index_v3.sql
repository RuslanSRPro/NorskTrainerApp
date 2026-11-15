-- 20261115160000_d10_naob_word_index_v3  (C-1115-08, rules of 15.11.2026; replaces the withdrawn, never applied
-- 20261115140000_d10_naob_word_index_v1 and 20261115150000_d10_naob_word_index_v2).
-- Together with verification/adapters/naob.ts (deploy lexical-worker). Stars depend on the structure of the material
-- found in a source, not on whether a page opened today:
--  5 article (word = headword; expression = own article / marked sub-article with its parent); 4 registered unit
--  without an article (an established record type of the source, never the result of a failed load); 3 Lexin /
--  Wiktionary entry; 2 mention (the whole unit in an example or quote - grey card); partial match - no stars.
--  * a search hit (NAOB search page, Ordbøkene search suggestion: original_quality search_page_match) is only a
--    CANDIDATE - kind "candidate", no stars (it was "mention", 2). Språkrådet is unchanged (decision of 14.11).
--  * NAOB article candidate not opened / not confirmed, or NAOB unavailable = check incomplete
--    (raw_preview.check_incomplete): no level from it, no lowering, the last confirmed evidence is kept.
--  * Ordbøkene search unavailable (raw_preview.lookup_fallback, articles opened by known numbers): an article found
--    that way is stored (it was opened now), the check counts as incomplete (no lowering, retried later); a fallback
--    that found nothing keeps the last confirmed Ordbøkene evidence. Fixes the completeness check, which read
--    lookup_fallback at the top level of the evidence, where the adapter never writes it.
--  * partial match (single words / components of an expression) gives no stars.
--  * before an update of verification_evidence (lexemes, expression_catalog) a source whose fresh check is
--    incomplete keeps its previous FOUND evidence with fresh_check = {status: incomplete, reason, checked_at};
--    a complete fresh answer (also "not found") replaces it. The rating lists such sources in fresh_incomplete.
--  * all stored ratings are recomputed.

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
        else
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
        if v_reg or v_basis = 'naob_article_heading' then v_kind := 'article'; end if;
      elsif v_pm = 'unknown' then null;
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
                  -- C-1115-08: the adapter writes it in raw_preview (the line above never matched)
                  AND coalesce(sc.evidence->'raw_preview'->>'lookup_fallback', '') = ''
                  -- C-1115-07: an answer marked incomplete (NAOB article candidate not opened / not confirmed,
                  -- NAOB pages unavailable)
                  AND coalesce(sc.evidence->'raw_preview'->>'check_incomplete', '') = '')
  FROM public.lexeme_source_checks sc
  WHERE sc.item_id = p_item_id
    AND sc.source IN ('Ordbokene', 'NAOB', 'Lexin', 'Språkrådet', 'Wiktionary');
$function$;

CREATE OR REPLACE FUNCTION private.d10_keep_confirmed_evidence_v1(p_old jsonb, p_new jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare
  v_src text;
  v_old jsonb;
  v_new jsonb;
  v_out jsonb := p_new;
  v_reason text;
  v_fresh boolean;
begin
  if p_old is null or jsonb_typeof(p_old) <> 'object' or p_new is null or jsonb_typeof(p_new) <> 'object' then
    return p_new;
  end if;
  -- a fresh-check evidence names at least one of the five sources; anything else is left as written
  v_fresh := p_new ?| array['Ordbokene', 'NAOB', 'Lexin', 'Wiktionary', 'Språkrådet'];
  if not v_fresh then return p_new; end if;
  foreach v_src in array array['Ordbokene', 'NAOB', 'Lexin', 'Wiktionary', 'Språkrådet'] loop
    v_old := p_old -> v_src;
    v_new := p_new -> v_src;
    if v_old is null or jsonb_typeof(v_old) <> 'object' or (v_old ->> 'found') is distinct from 'true' then
      continue;                                   -- nothing confirmed to keep
    end if;
    v_reason := case
      when v_new is null then 'source_not_answered'
      when jsonb_typeof(v_new) <> 'object' then 'source_not_answered'
      when (v_new -> 'evidence' -> 'raw_preview' ->> 'check_incomplete') = 'true'
        then coalesce(v_new -> 'evidence' -> 'raw_preview' ->> 'incomplete_reason', 'check_incomplete')
      when v_new ->> 'status' = 'failed' or v_new ->> 'quality' = 'error' then 'source_error'
      -- C-1115-08: Ordbøkene search unavailable and the fallback found nothing; an article found by the fallback
      -- was opened now and replaces the old evidence (the check still counts as incomplete)
      when coalesce(v_new -> 'evidence' -> 'raw_preview' ->> 'lookup_fallback', '') <> ''
           and (v_new ->> 'found') is distinct from 'true' then 'ordbokene_search_unavailable'
      else null end;
    if v_reason is null then continue; end if;   -- complete fresh answer: it replaces the old one
    v_out := v_out || jsonb_build_object(v_src, (v_old - 'fresh_check') || jsonb_build_object('fresh_check',
      jsonb_build_object('status', 'incomplete', 'reason', v_reason, 'checked_at', now())));
  end loop;
  return v_out;
end;
$function$;

CREATE OR REPLACE FUNCTION private.d10_keep_confirmed_evidence_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
begin
  new.verification_evidence := private.d10_keep_confirmed_evidence_v1(old.verification_evidence, new.verification_evidence);
  return new;
exception when others then
  raise warning 'd10 keep confirmed evidence (%): %', new.id, sqlerrm;   -- never blocks the pipeline
  return new;
end;
$function$;

DROP TRIGGER IF EXISTS trg_d10_keep_confirmed_evidence_lexeme_v1 ON public.lexemes;
CREATE TRIGGER trg_d10_keep_confirmed_evidence_lexeme_v1
  BEFORE UPDATE OF verification_evidence ON public.lexemes
  FOR EACH ROW WHEN (old.verification_evidence IS DISTINCT FROM new.verification_evidence)
  EXECUTE FUNCTION private.d10_keep_confirmed_evidence_trg_v1();

DROP TRIGGER IF EXISTS trg_d10_keep_confirmed_evidence_expression_v1 ON public.expression_catalog;
CREATE TRIGGER trg_d10_keep_confirmed_evidence_expression_v1
  BEFORE UPDATE OF verification_evidence ON public.expression_catalog
  FOR EACH ROW WHEN (old.verification_evidence IS DISTINCT FROM new.verification_evidence)
  EXECUTE FUNCTION private.d10_keep_confirmed_evidence_trg_v1();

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
