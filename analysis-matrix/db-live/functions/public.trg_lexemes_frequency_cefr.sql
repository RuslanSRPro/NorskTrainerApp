-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.trg_lexemes_frequency_cefr()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
declare
  v_result record;
begin
  -- Срабатывает только если frequency_rank ещё не проставлен —
  -- не перезаписывает существующие значения (включая ручные правки).
  if new.frequency_rank is null then
    select * into v_result
    from compute_frequency_and_cefr(new.lemma, new.pos = 'expression');

    new.frequency_rank := v_result.frequency_rank;

    -- cefr — строгий enum, не трогаем если уже задан (например, Kelly)
    if new.cefr is null and v_result.estimated_cefr is not null then
      new.cefr := v_result.estimated_cefr::cefr_level;
    end if;
  end if;

  return new;
end;
$function$
