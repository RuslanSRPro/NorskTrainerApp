-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.refresh_lexeme360_expression_trigger_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
-- D10_lexeme360_queue_v1 (02.11.2026): registration only. Same affected cards as before
-- (each root of the expression + cards of all expressions of that root, old/new lexeme_id), appended to
-- private.lexeme360_refresh_queue_v1 instead of recomputing the whole family per row.
declare
  affected_expression_id uuid;
  v_ids uuid[];
begin
  affected_expression_id := case when tg_op = 'DELETE' then old.id else new.id end;

  v_ids := ARRAY(
    select binding.root_lexeme_id
    from private.lexeme360_expression_roots_v1 binding
    where binding.expression_id = affected_expression_id
    union
    select expression.lexeme_id
    from private.lexeme360_expression_roots_v1 own_binding
    join private.lexeme360_expression_roots_v1 binding
      on binding.root_lexeme_id = own_binding.root_lexeme_id
    join public.expression_catalog expression
      on expression.id = binding.expression_id
    where own_binding.expression_id = affected_expression_id
      and expression.lexeme_id is not null
  );

  if tg_op in ('UPDATE', 'DELETE') and old.lexeme_id is not null then
    v_ids := v_ids || old.lexeme_id;
  end if;
  if tg_op in ('INSERT', 'UPDATE') and new.lexeme_id is not null then
    v_ids := v_ids || new.lexeme_id;
  end if;

  perform private.lexeme360_enqueue_v1(v_ids, 'expression_' || lower(tg_op));
  return null;
end;
$function$
