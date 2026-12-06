-- live definition (pg_get_functiondef), overloads: 1

-- args: 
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
$function$
