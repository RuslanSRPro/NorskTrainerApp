-- live definition (pg_get_functiondef), overloads: 1

-- args: 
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
  -- C-1201-04: classification is by the card's own POS, never by spelling or a neighboring card.
  if public.d10_is_reference_pos_v1(new.pos) then
    new.is_learning_lexeme := false;
    if nullif(new.dictionary_exclusion_reason,'') is null
       or new.dictionary_exclusion_reason like 'function_word%' then
      new.dictionary_exclusion_reason := 'function_word_pos_reference';
    end if;
    return new;
  end if;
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
$function$
