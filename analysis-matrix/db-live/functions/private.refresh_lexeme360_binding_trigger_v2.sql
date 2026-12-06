-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.refresh_lexeme360_binding_trigger_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  expression_lexeme_id uuid;
begin
  if tg_op in ('UPDATE', 'DELETE') then
    perform private.refresh_lexeme360_root_v2(old.root_lexeme_id);
  end if;
  if tg_op in ('INSERT', 'UPDATE')
    and (tg_op = 'INSERT' or new.root_lexeme_id is distinct from old.root_lexeme_id)
  then
    perform private.refresh_lexeme360_root_v2(new.root_lexeme_id);
  end if;

  select expression.lexeme_id into expression_lexeme_id
  from public.expression_catalog expression
  where expression.id = case
    when tg_op = 'DELETE' then old.expression_id
    else new.expression_id
  end;
  if expression_lexeme_id is not null then
    perform private.refresh_lexeme360_lexeme_v2(expression_lexeme_id);
  end if;
  return null;
end;
$function$
