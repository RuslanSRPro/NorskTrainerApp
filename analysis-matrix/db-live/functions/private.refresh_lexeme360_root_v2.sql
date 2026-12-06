-- live definition (pg_get_functiondef), overloads: 1

-- args: input_root_lexeme_id uuid
CREATE OR REPLACE FUNCTION private.refresh_lexeme360_root_v2(input_root_lexeme_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  affected_lexeme_id uuid;
begin
  perform private.refresh_lexeme360_lexeme_v2(input_root_lexeme_id);

  for affected_lexeme_id in
    select distinct expression.lexeme_id
    from private.lexeme360_expression_roots_v1 binding
    join public.expression_catalog expression
      on expression.id = binding.expression_id
    where binding.root_lexeme_id = input_root_lexeme_id
      and expression.lexeme_id is not null
  loop
    perform private.refresh_lexeme360_lexeme_v2(affected_lexeme_id);
  end loop;
end;
$function$
