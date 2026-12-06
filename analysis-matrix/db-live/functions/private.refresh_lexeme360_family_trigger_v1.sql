-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.refresh_lexeme360_family_trigger_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
begin
  if tg_op in ('UPDATE', 'DELETE') then
    perform private.refresh_lexeme360_family_v1(old.root_lemma);
  end if;

  if tg_op in ('INSERT', 'UPDATE') then
    if tg_op <> 'UPDATE'
      or private.normalize_lexeme360_root_v1(new.root_lemma)
        is distinct from
        private.normalize_lexeme360_root_v1(old.root_lemma)
      or to_jsonb(new) is distinct from to_jsonb(old)
    then
      perform private.refresh_lexeme360_family_v1(new.root_lemma);
    end if;
  end if;

  return null;
end;
$function$
