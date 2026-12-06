-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.get_lexeme360_ready_expressions_v2(p_lexeme_id uuid)
 RETURNS TABLE(lexeme_id uuid, expression_id uuid, lemma text, pos text, expression_subtype text, verification_status text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  select distinct
    expression.lexeme_id,
    expression.id,
    target.lemma,
    target.pos,
    expression.expression_subtype,
    expression.verification_status
  from private.lexeme360_roots_for_lexeme_v2(p_lexeme_id) family
  join private.lexeme360_expression_roots_v1 binding
    on binding.root_lexeme_id = family.root_lexeme_id
  join public.expression_catalog expression
    on expression.id = binding.expression_id
  join public.lexemes target on target.id = expression.lexeme_id
  where /* C-1201-05: never the opened card itself */ expression.lexeme_id is distinct from p_lexeme_id and expression.verification_status in (
      'multi_source', 'authoritative', 'usage_verified'
    )
    and private.lexeme360_subtype_is_displayable_v1(
      expression.expression_subtype,
      true
    )
    and target.is_learning_lexeme is not false
    and coalesce(target.dictionary_status, 'active') = 'active'
  order by target.lemma, expression.id;
$function$
