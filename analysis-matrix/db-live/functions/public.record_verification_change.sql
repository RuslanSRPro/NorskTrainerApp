-- live definition (pg_get_functiondef), overloads: 1

-- args: p_entity_type text, p_entity_id uuid, p_source text, p_new_verification_tier text, p_new_verification_status text, p_change_reason text, p_evidence jsonb
CREATE OR REPLACE FUNCTION public.record_verification_change(p_entity_type text, p_entity_id uuid, p_source text, p_new_verification_tier text, p_new_verification_status text, p_change_reason text, p_evidence jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_previous_row jsonb;
  v_new_row jsonb;
begin
  if p_entity_type = 'expression' then
    select to_jsonb(e.*) into v_previous_row
    from public.expression_catalog e
    where id = p_entity_id
    for update;

    if v_previous_row is null then
      raise exception 'expression_catalog row % not found', p_entity_id;
    end if;

    update public.expression_catalog
    set
      verification_tier = p_new_verification_tier,
      verification_status = p_new_verification_status,
      verification_version = verification_version + 1,
      source_checked_at = now(),
      updated_at = now()
    where id = p_entity_id
    returning to_jsonb(expression_catalog.*) into v_new_row;

  elsif p_entity_type = 'lexeme' then
    select to_jsonb(l.*) into v_previous_row
    from public.lexemes l
    where id = p_entity_id
    for update;

    if v_previous_row is null then
      raise exception 'lexemes row % not found', p_entity_id;
    end if;

    update public.lexemes
    set
      verification_tier = p_new_verification_tier,
      verification_status = p_new_verification_status,
      verification_version = verification_version + 1,
      source_checked_at = now(),
      updated_at = now()
    where id = p_entity_id
    returning to_jsonb(lexemes.*) into v_new_row;

  else
    raise exception 'Unknown entity_type: %', p_entity_type;
  end if;

  insert into public.verification_history (
    entity_type,
    entity_id,
    source,
    previous_verification_tier,
    new_verification_tier,
    previous_verification_status,
    new_verification_status,
    previous_row,
    new_row,
    change_reason,
    evidence,
    checked_at
  )
  values (
    p_entity_type,
    p_entity_id,
    p_source,
    v_previous_row ->> 'verification_tier',
    p_new_verification_tier,
    v_previous_row ->> 'verification_status',
    p_new_verification_status,
    v_previous_row,
    v_new_row,
    p_change_reason,
    p_evidence,
    now()
  );
end;
$function$
