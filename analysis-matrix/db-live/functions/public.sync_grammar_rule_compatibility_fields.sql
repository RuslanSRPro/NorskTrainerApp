-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.sync_grammar_rule_compatibility_fields()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  -- Новое поле является главным источником parser actions.
  if new.parser_actions is distinct from old.parser_actions then
    new.actions := new.parser_actions;

  elsif new.actions is distinct from old.actions then
    new.parser_actions := new.actions;
  end if;


  -- Новое поле является главным источником explanation.
  if new.learning_explanation
       is distinct from old.learning_explanation
  then
    new.explanations := new.learning_explanation;

  elsif new.explanations is distinct from old.explanations then
    new.learning_explanation := new.explanations;
  end if;


  return new;
end;
$function$
