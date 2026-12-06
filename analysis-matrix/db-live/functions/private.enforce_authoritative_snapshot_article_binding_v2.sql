-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.enforce_authoritative_snapshot_article_binding_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_bound_article_ids bigint[];
begin
  select array_agg(binding.article_id order by binding.article_id)
  into v_bound_article_ids
  from private.authoritative_morphology_article_bindings_v2 as binding
  where binding.lexeme_id = new.lexeme_id
    and binding.dictionary_code = any(new.dictionaries)
    and binding.pos = new.requested_pos
    and binding.is_active;

  if v_bound_article_ids is not null
     and new.source_article_ids is distinct from v_bound_article_ids then
    raise exception using errcode = '55000', message = 'ARTICLE_BINDING_MISMATCH';
  end if;
  return new;
end;
$function$
