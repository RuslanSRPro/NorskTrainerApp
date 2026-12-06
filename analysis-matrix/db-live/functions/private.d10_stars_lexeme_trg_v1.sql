-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_stars_lexeme_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
begin
  if tg_op = 'DELETE' then
    delete from public.verification_stars_v1 where entity_type = 'lexeme' and entity_id = old.id;
    return old;
  end if;
  begin
    perform private.d10_stars_upsert_v1('lexeme', new.id, new.verification_evidence, new.pos);
  exception when others then
    raise warning 'd10 stars (lexeme %): %', new.id, sqlerrm;
  end;
  return new;
end;
$function$
