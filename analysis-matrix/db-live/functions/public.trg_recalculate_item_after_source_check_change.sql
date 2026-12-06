-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.trg_recalculate_item_after_source_check_change()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if tg_op = 'DELETE' then
    perform recalculate_lexeme_processing_item(old.item_id);
    return old;
  end if;

  perform recalculate_lexeme_processing_item(new.item_id);
  return new;
end;
$function$
