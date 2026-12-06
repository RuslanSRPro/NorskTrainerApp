-- live definition (pg_get_functiondef), overloads: 1

-- args: input_root text
CREATE OR REPLACE FUNCTION private.refresh_lexeme360_family_v1(input_root text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  normalized_root text;
  root_lexeme_count integer := 0;
  root_lexeme_id uuid;
  ready_count integer := 0;
  candidate_count integer := 0;
  member_ids uuid[] := '{}'::uuid[];
begin
  normalized_root := private.normalize_lexeme360_root_v1(input_root);

  if normalized_root is null then
    return;
  end if;

  select count(*), (array_agg(l.id order by l.id))[1]
  into root_lexeme_count, root_lexeme_id
  from public.lexemes l
  where private.normalize_lexeme360_root_v1(l.lemma) = normalized_root
    and l.is_learning_lexeme is not false
    and coalesce(l.dictionary_status, 'active') = 'active';

  -- Ready members use exact expression_catalog.lexeme_id identity.
  select
    count(distinct ec.id),
    coalesce(
      array_agg(distinct ec.lexeme_id)
        filter (where ec.lexeme_id is not null),
      '{}'::uuid[]
    )
  into ready_count, member_ids
  from public.expression_catalog ec
  join public.lexemes target
    on target.id = ec.lexeme_id
  where private.normalize_lexeme360_root_v1(ec.root_lemma) = normalized_root
    and ec.verification_status in (
      'multi_source',
      'authoritative',
      'usage_verified'
    )
    and nullif(btrim(ec.lemma), '') is not null
    and private.lexeme360_subtype_is_displayable_v1(
      ec.expression_subtype,
      true
    )
    and target.is_learning_lexeme is not false
    and coalesce(target.dictionary_status, 'active') = 'active';

  -- Candidate expressions are attached only to one unambiguous active root.
  -- They remain candidates/grey cards; this projection does not promote them.
  if root_lexeme_count = 1 then
    select count(distinct ec.id)
    into candidate_count
    from public.expression_catalog ec
    where private.normalize_lexeme360_root_v1(ec.root_lemma) =
      normalized_root
      and private.lexeme360_candidate_is_displayable_v1(to_jsonb(ec));

    if not root_lexeme_id = any(member_ids) then
      member_ids := array_append(member_ids, root_lexeme_id);
    end if;
  else
    candidate_count := 0;
    root_lexeme_id := null;
  end if;

  -- Remove a stale projection from rows no longer belonging to the family.
  update public.lexemes l
  set
    lexeme360_root_lemma = null,
    lexeme360_ready_count = 0,
    lexeme360_candidate_count = 0,
    lexeme360_policy_version = 'lexeme360-family/v1',
    lexeme360_refreshed_at = clock_timestamp()
  where private.normalize_lexeme360_root_v1(l.lexeme360_root_lemma) =
      normalized_root
    and not (l.id = any(member_ids));

  -- Every exact ready member receives the family projection.
  -- The unique root also receives qualified candidate counts.
  update public.lexemes l
  set
    lexeme360_root_lemma = normalized_root,
    lexeme360_ready_count = ready_count,
    lexeme360_candidate_count = candidate_count,
    lexeme360_policy_version = 'lexeme360-family/v1',
    lexeme360_refreshed_at = clock_timestamp()
  where l.id = any(member_ids);
end;
$function$
