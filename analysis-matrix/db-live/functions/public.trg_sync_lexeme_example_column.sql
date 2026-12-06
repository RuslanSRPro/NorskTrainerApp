-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.trg_sync_lexeme_example_column()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
declare
  v_lexeme_id uuid;
  v_old_lexeme_id uuid;
begin
  if TG_OP = 'DELETE' then
    v_old_lexeme_id := OLD.lexeme_id;
    if v_old_lexeme_id is null and OLD.expression_id is not null then
      select lexeme_id into v_old_lexeme_id
      from public.expression_catalog
      where id = OLD.expression_id;
    end if;
    perform public.sync_lexeme_example_column(v_old_lexeme_id);
    return OLD;
  end if;

  v_lexeme_id := NEW.lexeme_id;
  if v_lexeme_id is null and NEW.expression_id is not null then
    select lexeme_id into v_lexeme_id
    from public.expression_catalog
    where id = NEW.expression_id;
  end if;

  perform public.sync_lexeme_example_column(v_lexeme_id);

  if TG_OP = 'UPDATE' then
    v_old_lexeme_id := OLD.lexeme_id;
    if v_old_lexeme_id is null and OLD.expression_id is not null then
      select lexeme_id into v_old_lexeme_id
      from public.expression_catalog
      where id = OLD.expression_id;
    end if;

    if v_old_lexeme_id is distinct from v_lexeme_id then
      perform public.sync_lexeme_example_column(v_old_lexeme_id);
    end if;
  end if;

  return NEW;
end;
$function$
