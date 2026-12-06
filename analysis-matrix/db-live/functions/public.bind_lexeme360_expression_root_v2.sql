-- live definition (pg_get_functiondef), overloads: 1

-- args: p_expression_id uuid, p_parent_article_id bigint, p_dictionary_code text, p_parent_lemma text
CREATE OR REPLACE FUNCTION public.bind_lexeme360_expression_root_v2(p_expression_id uuid, p_parent_article_id bigint, p_dictionary_code text, p_parent_lemma text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  resolved_root_id uuid;
  resolved_pos text;
begin
  select min(alias.lexeme_id::text)::uuid, min(alias.pos)
  into resolved_root_id, resolved_pos
  from public.lexeme_headword_aliases_v2 alias
  where alias.dictionary_code = lower(btrim(p_dictionary_code))
    and alias.article_id = p_parent_article_id
    and alias.normalized_headword =
      private.normalize_lexeme360_root_v1(p_parent_lemma)
    and alias.is_active
  having count(distinct alias.lexeme_id) = 1;

  if resolved_root_id is null then
    return null;
  end if;

  insert into private.lexeme360_expression_roots_v1 (
    expression_id, root_lexeme_id, source_kind, dictionary_code,
    source_article_id, source_pos, evidence, updated_at
  ) values (
    p_expression_id, resolved_root_id, 'ordbokene_parent_article',
    lower(btrim(p_dictionary_code)), p_parent_article_id, resolved_pos,
    jsonb_build_object(
      'resolver', 'lexeme_headword_aliases_v2',
      'policy', 'exact_article_headword_identity'
    ), clock_timestamp()
  )
  on conflict (expression_id, root_lexeme_id) do update set
    source_kind = excluded.source_kind,
    dictionary_code = excluded.dictionary_code,
    source_article_id = excluded.source_article_id,
    source_pos = excluded.source_pos,
    evidence = excluded.evidence,
    updated_at = excluded.updated_at;

  return resolved_root_id;
end;
$function$
