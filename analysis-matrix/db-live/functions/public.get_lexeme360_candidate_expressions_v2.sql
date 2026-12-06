-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.get_lexeme360_candidate_expressions_v2(p_lexeme_id uuid)
 RETURNS TABLE(id uuid, lemma text, expression_subtype text, status text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  select distinct
    expression.id,
    expression.lemma,
    expression.expression_subtype,
    expression.verification_status
  from private.lexeme360_roots_for_lexeme_v2(p_lexeme_id) family
  join private.lexeme360_expression_roots_v1 binding
    on binding.root_lexeme_id = family.root_lexeme_id
  join public.expression_catalog expression
    on expression.id = binding.expression_id
  left join public.lexemes target on target.id = expression.lexeme_id
  where private.lexeme360_candidate_is_displayable_v1(to_jsonb(expression))
    or (
      expression.verification_status in (
        'multi_source', 'authoritative', 'usage_verified'
      )
      and target.id is not null
      and target.is_learning_lexeme is false
      and coalesce(target.dictionary_status, 'active') = 'active'
      and private.lexeme360_subtype_is_displayable_v1(
        expression.expression_subtype,
        true
      )
    )
  order by expression.lemma, expression.id;
$function$
