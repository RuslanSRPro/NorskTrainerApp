-- 20261117100000_d10_function_word_cards_v1.sql
-- C-1117-01 (agreed 17.11.2026, function words, principles A-D):
--  A. d10_admission_decision_v1: a function word (rule_type function_word, a rule without a part of speech) is no
--     longer rejected - it is admitted as a REFERENCE card ('function_word_reference': true): the card is created,
--     verified, translated and gets an example like any other card. The existing exception (noun / verb / adjective
--     with its own Ordbokene article -> an ordinary card) is kept unchanged.
--  B. Trigger d10_function_word_card_mark_v1 on public.lexemes (insert, change of lemma or part of speech): the mark
--     "not for learning" is put on the CARD, not on the word:
--       - lemma in the function-word rules and the card's part of speech is not noun / verb / adjective (or unknown)
--         -> is_learning_lexeme = false, dictionary_exclusion_reason = the rule's reason (function_word_<class>),
--            dictionary_status stays / becomes 'active' (filters by 'excluded' no longer switch the card off);
--       - noun / verb / adjective confirmed by its own Ordbokene or NAOB article of that part of speech, AND another
--         card of the same lemma with a non-lexical part of speech exists (so a text resolves the preposition to the
--         preposition card, not to "ved" = firewood; rule F1 of 13.10.2026) -> an ordinary learning card;
--       - confirmed, but no function-word card of the lemma yet -> unchanged (F1);
--       - noun / verb / adjective without that confirmation (the suspicious noun "på") -> not for learning.
--  C. The existing function-word cards: 'excluded' -> 'active', not for learning (the trigger, below).
--  The rules table is unchanged (a rule with a part of speech would not match a card whose part of speech is not
--  known yet). promote_verification_results_for_job is unchanged: it calls d10_admission_decision_v1.
--  Guard: stops if the live d10_admission_decision_v1 is not the one read on 17.11.2026 (query 590).
begin;

do $guard$
declare v_key text;
begin
  select md5(regexp_replace(p.prosrc, '\s+', '', 'g')) into v_key
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'd10_admission_decision_v1';
  if v_key is distinct from 'ef097ba31fbedd6999ebaf30b7f718dd' then
    raise exception 'BASE_CHANGED: d10_admission_decision_v1 key %, expected ef097ba31fbedd6999ebaf30b7f718dd', v_key;
  end if;
end
$guard$;

CREATE OR REPLACE FUNCTION public.d10_admission_decision_v1(p_evidence jsonb, p_lemma text, p_surface_form text DEFAULT NULL::text, p_pos text DEFAULT NULL::text, p_match_type text DEFAULT 'token'::text, p_verification_tier text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_decision jsonb := public.dictionary_admission_decision(
    p_lemma, p_surface_form, p_pos, p_match_type, p_verification_tier);
  v_pos text := lower(btrim(coalesce(p_pos, '')));
  v_ord jsonb := p_evidence -> 'Ordbokene';
  v_rule_pos text;
begin
  if coalesce((v_decision ->> 'admit')::boolean, false)
     or v_decision ->> 'rule_type' is distinct from 'function_word' then
    return v_decision;
  end if;

  -- Only a rule written without a part of speech.
  select r.pos into v_rule_pos
  from public.dictionary_admission_rules r
  where r.id::text = v_decision ->> 'rule_id';
  if not found or v_rule_pos is not null then
    return v_decision;
  end if;

  -- Ordbøkene confirmed an own Bokmål article of this part of speech.
  if v_pos in ('noun', 'verb', 'adjective')
     and v_ord is not null
     and (v_ord ->> 'found') = 'true'
     and (v_ord ->> 'registered_entry') = 'true'
     and v_ord -> 'evidence' -> 'raw_preview' ->> 'dictionary_code' = 'bm'
     and lower(v_ord -> 'evidence' -> 'raw_preview' ->> 'pos') = v_pos
     and jsonb_typeof(v_ord -> 'evidence' -> 'raw_preview' -> 'article_ids') = 'array'
     and jsonb_array_length(v_ord -> 'evidence' -> 'raw_preview' -> 'article_ids') > 0 then
    return jsonb_build_object(
      'admit', true,
      'status', 'allowed',
      'reason', 'lexical_pos_ordbokene_article',
      'overridden_rule_id', v_decision ->> 'rule_id',
      'overridden_reason', v_decision ->> 'reason');
  end if;

  -- C-1117-01 (A): a function word becomes a reference card (full processing, not for learning: trigger on lexemes)
  return jsonb_build_object(
    'admit', true,
    'status', 'allowed',
    'reason', 'function_word_reference',
    'function_word_reference', true,
    'function_word_reason', v_decision ->> 'reason',
    'overridden_rule_id', v_decision ->> 'rule_id');
end;
$function$;

-- B. the mark is put on the card
CREATE OR REPLACE FUNCTION public.d10_function_word_card_mark_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_reason text;
  v_base text := lower(split_part(btrim(coalesce(new.pos, '')), '_', 1));
  v_ev jsonb := coalesce(new.verification_evidence, '{}'::jsonb);
  v_confirmed boolean;
  v_other boolean;
begin
  select r.reason into v_reason
  from public.dictionary_admission_rules r
  where r.is_active = true and r.rule_type = 'function_word' and r.pos is null
    and r.normalized_value = lower(btrim(coalesce(new.lemma, '')))
  order by r.priority asc
  limit 1;

  if v_reason is null then
    return new;   -- not a function word: nothing changes
  end if;

  if v_base in ('noun', 'verb', 'adjective') then
    v_confirmed :=
      (    v_ev -> 'Ordbokene' ->> 'registered_entry' = 'true'
       and v_ev -> 'Ordbokene' -> 'evidence' ->> 'pos_match' = 'match')
      or ( v_ev -> 'NAOB' ->> 'registered_entry' = 'true'
       and v_ev -> 'NAOB' -> 'evidence' ->> 'pos_match' = 'match');
    select exists (
      select 1 from public.lexemes o
      where lower(btrim(o.lemma)) = lower(btrim(new.lemma)) and o.id is distinct from new.id
        and lower(split_part(btrim(coalesce(o.pos, '')), '_', 1)) not in ('noun', 'verb', 'adjective', 'expression', '', 'unknown')
    ) into v_other;
    if coalesce(v_confirmed, false) and coalesce(v_other, false) then
      -- an ordinary word that shares its spelling with a function word ("ved" = firewood): a learning card
      if coalesce(new.dictionary_exclusion_reason, '') like 'function_word%' then
        new.is_learning_lexeme := true;
        new.dictionary_exclusion_reason := null;
        if new.dictionary_status = 'excluded' then new.dictionary_status := 'active'; end if;
      end if;
      return new;
    end if;
    if coalesce(v_confirmed, false) then
      -- confirmed, but no function-word card of this lemma yet: unchanged (rule F1 - a text would resolve the
      -- function word to this card); the next analysis creates the function-word card, then this one is re-marked
      return new;
    end if;
  end if;

  -- the function-word card itself (or an unconfirmed lexical one): full processing, not for learning
  new.is_learning_lexeme := false;
  new.dictionary_exclusion_reason := v_reason;
  if new.dictionary_status = 'excluded' or new.dictionary_status is null then new.dictionary_status := 'active'; end if;
  return new;
end;
$function$;

DROP TRIGGER IF EXISTS d10_function_word_card_mark_v1 ON public.lexemes;
CREATE TRIGGER d10_function_word_card_mark_v1
  BEFORE INSERT OR UPDATE OF lemma, pos ON public.lexemes
  FOR EACH ROW EXECUTE FUNCTION public.d10_function_word_card_mark_v1();

-- B2. a new function-word card (preposition "ved") lets the lexical card of the same lemma ("ved" = firewood)
-- be re-marked: its marks are evaluated again by the trigger above
CREATE OR REPLACE FUNCTION public.d10_function_word_card_siblings_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if new.is_learning_lexeme = false and coalesce(new.dictionary_exclusion_reason, '') like 'function_word%'
     and lower(split_part(btrim(coalesce(new.pos, '')), '_', 1)) not in ('noun', 'verb', 'adjective', 'expression', '', 'unknown') then
    update public.lexemes o set pos = o.pos
    where lower(btrim(o.lemma)) = lower(btrim(new.lemma)) and o.id <> new.id
      and lower(split_part(btrim(coalesce(o.pos, '')), '_', 1)) in ('noun', 'verb', 'adjective')
      and coalesce(o.dictionary_exclusion_reason, '') like 'function_word%';
  end if;
  return null;
end;
$function$;

DROP TRIGGER IF EXISTS d10_function_word_card_siblings_v1 ON public.lexemes;
CREATE TRIGGER d10_function_word_card_siblings_v1
  AFTER INSERT ON public.lexemes
  FOR EACH ROW EXECUTE FUNCTION public.d10_function_word_card_siblings_v1();

-- C. the existing cards of function words (and the cards marked function_word_* before): through the trigger
UPDATE public.lexemes l
   SET pos = l.pos, updated_at = now()
 WHERE lower(btrim(l.lemma)) IN (SELECT r.normalized_value FROM public.dictionary_admission_rules r
                                  WHERE r.is_active AND r.rule_type = 'function_word' AND r.pos IS NULL)
    OR coalesce(l.dictionary_exclusion_reason, '') LIKE 'function_word%';

commit;
