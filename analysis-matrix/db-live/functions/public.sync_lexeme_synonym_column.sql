-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.sync_lexeme_synonym_column(p_lexeme_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare
  v_synonyms jsonb;
  v_verified_only boolean := public.d10_synonym_publication_on_v1();
begin
  if p_lexeme_id is null then
    return;
  end if;

  -- Собираем связи, где ИСТОЧНИК — эта лексема (напрямую как lexeme, либо
  -- как expression, чей expression_catalog.lexeme_id указывает на неё).
  -- D10 29.10.2026 (stage C): с включённой публикацией — только проверенные
  -- связи (status verified); старые непроверенные скрыты, не удалены.
  select jsonb_agg(
    jsonb_build_object(
      'text', r.target_text,
      'resolved', (r.target_entity_id is not null),
      'target_entity_type', r.target_entity_type,
      'target_entity_id', r.target_entity_id,
      'confidence', r.confidence,
      'source', r.source,
      'decision', r.relation_class
    )
    order by (r.target_entity_id is not null) desc, r.confidence desc
  )
  into v_synonyms
  from public.authoritative_semantic_relations r
  where r.relation_type = 'synonym'
    and (not v_verified_only or r.status = 'verified')
    and (
      (r.source_entity_type = 'lexeme' and r.source_entity_id = p_lexeme_id)
      or (
        r.source_entity_type = 'expression'
        and r.source_entity_id in (
          select id from public.expression_catalog where lexeme_id = p_lexeme_id
        )
      )
    );

  update public.lexemes
  set synonyms = v_synonyms
  where id = p_lexeme_id
    and synonyms is distinct from v_synonyms;
end;
$function$
