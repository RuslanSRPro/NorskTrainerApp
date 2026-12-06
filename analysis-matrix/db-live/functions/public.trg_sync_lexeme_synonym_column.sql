-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.trg_sync_lexeme_synonym_column()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
-- D10_synonym_queue_v2 (02.11.2026): registration only. The cards whose lexemes.synonyms must be rebuilt are
-- computed exactly as before and appended to private.synonym_column_queue_v1; public.synonym_refresh_drain_v1
-- rebuilds them with the unchanged public.sync_lexeme_synonym_column, locking cards in id order (SKIP LOCKED).
declare
  v_lexeme_id uuid;
  v_old_lexeme_id uuid;
begin
  if TG_OP = 'DELETE' then
    if OLD.relation_type != 'synonym' then
      return OLD;
    end if;

    if OLD.source_entity_type = 'lexeme' then
      v_old_lexeme_id := OLD.source_entity_id;
    elsif OLD.source_entity_type = 'expression' then
      select lexeme_id into v_old_lexeme_id
      from public.expression_catalog
      where id = OLD.source_entity_id;
    end if;

    perform private.synonym_column_enqueue_v1(ARRAY[v_old_lexeme_id]);
    return OLD;
  end if;

  if NEW.relation_type != 'synonym' then
    return NEW;
  end if;

  if NEW.source_entity_type = 'lexeme' then
    v_lexeme_id := NEW.source_entity_id;
  elsif NEW.source_entity_type = 'expression' then
    select lexeme_id into v_lexeme_id
    from public.expression_catalog
    where id = NEW.source_entity_id;
  end if;

  if TG_OP = 'UPDATE' then
    if OLD.source_entity_type = 'lexeme' then
      v_old_lexeme_id := OLD.source_entity_id;
    elsif OLD.source_entity_type = 'expression' then
      select lexeme_id into v_old_lexeme_id
      from public.expression_catalog
      where id = OLD.source_entity_id;
    end if;
  end if;

  perform private.synonym_column_enqueue_v1(ARRAY[v_lexeme_id, v_old_lexeme_id]);
  return NEW;
end;
$function$
