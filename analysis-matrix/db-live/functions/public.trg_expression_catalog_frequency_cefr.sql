-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.trg_expression_catalog_frequency_cefr()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
declare
  v_result record;
begin
  if new.frequency_rank is null then
    select * into v_result
    from compute_frequency_and_cefr(new.lemma, true);

    new.frequency_rank := v_result.frequency_rank;
  end if;

  return new;
end;
$function$
