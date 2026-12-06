-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pattern jsonb
CREATE OR REPLACE FUNCTION public.validate_canonical_phrase_pattern_v1(p_pattern jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_strategy text;
  v_phrase_type text;
  v_operator jsonb;
  v_operator_count integer;
  v_field text;
  v_value jsonb;
begin
  ----------------------------------------------------------------------
  -- 1. Common canonical Runtime IR shape.
  ----------------------------------------------------------------------

  if p_pattern is null
     or jsonb_typeof(p_pattern) <> 'object'
  then
    return false;
  end if;

  if p_pattern->>'runtime_ir_version' <> '1.0'
     or nullif(trim(p_pattern->>'manifest_code'), '') is null
     or jsonb_typeof(p_pattern->'bindings') <> 'object'
     or jsonb_typeof(p_pattern->'condition') <> 'object'
  then
    return false;
  end if;

  v_strategy := nullif(trim(p_pattern->>'build_strategy'), '');
  v_phrase_type := nullif(trim(p_pattern->>'phrase_type'), '');

  if v_strategy is null
     or v_phrase_type is null
  then
    return false;
  end if;


  ----------------------------------------------------------------------
  -- 2. Resolve the strategy exclusively from phrase_operator_contract_v2.
  --
  -- No hardcoded strategy list is maintained here.
  ----------------------------------------------------------------------

  select count(*)
  into v_operator_count
  from jsonb_array_elements(
    public.phrase_operator_contract_v2()->'operators'
  ) op
  where op->>'build_strategy' = v_strategy
    and jsonb_typeof(op->'phrase_types') = 'array'
    and exists (
      select 1
      from jsonb_array_elements_text(op->'phrase_types') pt
      where pt = v_phrase_type
    );

  if v_operator_count <> 1 then
    return false;
  end if;


  select op
  into v_operator
  from jsonb_array_elements(
    public.phrase_operator_contract_v2()->'operators'
  ) op
  where op->>'build_strategy' = v_strategy
    and jsonb_typeof(op->'phrase_types') = 'array'
    and exists (
      select 1
      from jsonb_array_elements_text(op->'phrase_types') pt
      where pt = v_phrase_type
    )
  limit 1;


  if v_operator is null
     or jsonb_typeof(v_operator->'required_pattern_fields') <> 'array'
  then
    return false;
  end if;


  ----------------------------------------------------------------------
  -- 3. Generic required-field validation.
  --
  -- The operator contract owns WHICH fields are required.
  -- This validator only checks that those fields are materially present.
  ----------------------------------------------------------------------

  for v_field in
    select jsonb_array_elements_text(
      v_operator->'required_pattern_fields'
    )
  loop

    if not (p_pattern ? v_field) then
      return false;
    end if;

    v_value := p_pattern->v_field;

    if v_value is null
       or v_value = 'null'::jsonb
    then
      return false;
    end if;

    if jsonb_typeof(v_value) = 'string'
       and nullif(trim(p_pattern->>v_field), '') is null
    then
      return false;
    end if;

    if jsonb_typeof(v_value) = 'array'
       and jsonb_array_length(v_value) = 0
    then
      return false;
    end if;

    if jsonb_typeof(v_value) = 'object'
       and v_value = '{}'::jsonb
    then
      return false;
    end if;

  end loop;


  return true;
end;
$function$
