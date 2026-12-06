-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.trg_sync_lexeme_form_columns()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if TG_OP = 'DELETE' then
    perform public.sync_lexeme_form_columns(OLD.lexeme_id);
    return OLD;
  end if;

  perform public.sync_lexeme_form_columns(NEW.lexeme_id);

  if TG_OP = 'UPDATE' and OLD.lexeme_id is distinct from NEW.lexeme_id then
    perform public.sync_lexeme_form_columns(OLD.lexeme_id);
  end if;

  return NEW;
end;
$function$
