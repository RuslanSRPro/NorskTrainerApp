-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.validate_authoritative_article_binding_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_normalized_lexeme text;
  v_pos text;
begin
  select
    lower(btrim(lexeme.lemma)),
    lexeme.pos
  into v_normalized_lexeme, v_pos
  from public.lexemes as lexeme
  where lexeme.id = new.lexeme_id;

  if not found then
    raise exception using errcode = 'P0002', message = 'LEXEME_NOT_FOUND';
  end if;
  if new.pos is distinct from v_pos then
    raise exception using errcode = '55000', message = 'ARTICLE_BINDING_POS_MISMATCH';
  end if;
  if lower(btrim(new.normalized_lemma)) is distinct from v_normalized_lexeme then
    raise exception using errcode = '55000', message = 'ARTICLE_BINDING_LEMMA_MISMATCH';
  end if;

  new.normalized_lemma := v_normalized_lexeme;
  new.updated_at := now();
  return new;
end;
$function$
