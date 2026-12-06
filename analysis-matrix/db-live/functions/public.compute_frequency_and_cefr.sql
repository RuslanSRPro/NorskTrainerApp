-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lemma text, p_is_expression boolean
CREATE OR REPLACE FUNCTION public.compute_frequency_and_cefr(p_lemma text, p_is_expression boolean)
 RETURNS TABLE(frequency_rank integer, estimated_cefr text)
 LANGUAGE plpgsql
AS $function$
declare
  v_rank integer;
begin
  if p_is_expression then
    -- Для выражений — минимальный ранг среди слов-компонентов
    select min(wf.frequency_rank)
    into v_rank
    from unnest(string_to_array(lower(p_lemma), ' ')) as word(w)
    join word_frequency_reference wf on wf.normalized_word = word.w;
  else
    -- Для прямых лемм — точное совпадение
    select wf.frequency_rank
    into v_rank
    from word_frequency_reference wf
    where wf.normalized_word = lower(p_lemma)
    limit 1;
  end if;

  return query select
    v_rank,
    case
      when v_rank is null then null
      when v_rank <= 500 then 'A1'
      when v_rank <= 1500 then 'A2'
      when v_rank <= 4000 then 'B1'
      when v_rank <= 10000 then 'B2'
      when v_rank <= 25000 then 'C1'
      else 'C2'
    end;
end;
$function$
