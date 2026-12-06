-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.get_lexeme360_expression_relations(p_lexeme_id uuid)
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, relation_type text, expression_subtype text, confidence text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    ec.lexeme_id,
    lx.lemma,
    lx.pos,
    asr.relation_type,
    ec.expression_subtype,
    asr.confidence
  from public.authoritative_semantic_relations asr
  join public.expression_catalog ec
    on ec.id = asr.target_entity_id
  join public.lexemes lx
    on lx.id = ec.lexeme_id
  where asr.source_entity_id = p_lexeme_id
    and asr.relation_type = 'has_expression'
    and asr.target_entity_type = 'expression'
    and ec.lexeme_id is not null
    and asr.status in ('candidate', 'trusted');
$function$
