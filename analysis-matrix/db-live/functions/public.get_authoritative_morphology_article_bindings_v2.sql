-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[]
CREATE OR REPLACE FUNCTION public.get_authoritative_morphology_article_bindings_v2(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, dictionary_code text, article_id bigint, normalized_lemma text, pos text, evidence_ids text[], provider_version text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_lexeme_ids is null
     or cardinality(p_lexeme_ids) < 1
     or cardinality(p_lexeme_ids) > 25
     or exists (select 1 from unnest(p_lexeme_ids) as item(id) where id is null)
  then
    raise exception using errcode = '22023', message = 'LEXEME_IDS_MUST_CONTAIN_1_TO_25';
  end if;

  return query
  select
    binding.lexeme_id,
    binding.dictionary_code,
    binding.article_id,
    binding.normalized_lemma,
    binding.pos,
    binding.evidence_ids,
    binding.provider_version
  from private.authoritative_morphology_article_bindings_v2 as binding
  where binding.lexeme_id = any(p_lexeme_ids)
    and binding.is_active
  order by binding.lexeme_id, binding.article_id;
end;
$function$
