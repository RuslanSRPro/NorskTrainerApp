-- live definition (pg_get_functiondef), overloads: 1

-- args: input_lexeme_id uuid
CREATE OR REPLACE FUNCTION private.lexeme360_roots_for_lexeme_v2(input_lexeme_id uuid)
 RETURNS TABLE(root_lexeme_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  select input_lexeme_id
  where exists (
    select 1
    from private.lexeme360_expression_roots_v1 binding
    where binding.root_lexeme_id = input_lexeme_id
  )
  union
  select binding.root_lexeme_id
  from public.expression_catalog expression
  join private.lexeme360_expression_roots_v1 binding
    on binding.expression_id = expression.id
  where expression.lexeme_id = input_lexeme_id;
$function$
