-- live definition (pg_get_functiondef), overloads: 1

-- args: input_lexeme_id uuid
CREATE OR REPLACE FUNCTION private.refresh_lexeme360_lexeme_v2(input_lexeme_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  ready_count integer := 0;
  candidate_count integer := 0;
  display_root text;
begin
  select
    count(distinct expression.id)::integer,
    min(private.normalize_lexeme360_root_v1(root.lemma))
  into ready_count, display_root
  from private.lexeme360_roots_for_lexeme_v2(input_lexeme_id) family
  join public.lexemes root on root.id = family.root_lexeme_id
  join private.lexeme360_expression_roots_v1 binding
    on binding.root_lexeme_id = family.root_lexeme_id
  join public.expression_catalog expression
    on expression.id = binding.expression_id
  join public.lexemes target on target.id = expression.lexeme_id
  where expression.verification_status in (
      'multi_source', 'authoritative', 'usage_verified'
    )
    and nullif(btrim(expression.lemma), '') is not null
    and private.lexeme360_subtype_is_displayable_v1(
      expression.expression_subtype,
      true
    )
    and target.is_learning_lexeme is not false
    and coalesce(target.dictionary_status, 'active') = 'active';

  select count(distinct expression.id)::integer
  into candidate_count
  from private.lexeme360_roots_for_lexeme_v2(input_lexeme_id) family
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
    );

  update public.lexemes
  set
    lexeme360_root_lemma = display_root,
    lexeme360_ready_count = ready_count,
    lexeme360_candidate_count = candidate_count,
    lexeme360_policy_version = 'lexeme360-family/v2-root-identity',
    lexeme360_refreshed_at = clock_timestamp()
  where id = input_lexeme_id;
end;
$function$
