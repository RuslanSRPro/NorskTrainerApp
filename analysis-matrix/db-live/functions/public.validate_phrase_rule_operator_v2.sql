-- live definition (pg_get_functiondef), overloads: 1

-- args: p_rule_id uuid
CREATE OR REPLACE FUNCTION public.validate_phrase_rule_operator_v2(p_rule_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  r record;
  v_op jsonb;
  v_actions jsonb;
  v_unknown jsonb;
  v_registered boolean := false;
  v_fields_ok boolean := true;
  v_field text;
begin
  select
    id,
    code,
    pattern_type,
    pattern,
    actions
  into r
  from public.grammar_rules
  where id = p_rule_id;

  if r.id is null then
    return jsonb_build_object(
      'status',
      'not_found',
      'rule_id',
      p_rule_id
    );
  end if;

  if r.pattern_type <> 'phrase_pattern' then
    return jsonb_build_object(
      'status',
      'wrong_pattern_type',
      'rule_id',
      p_rule_id,
      'pattern_type',
      r.pattern_type
    );
  end if;

  select value
  into v_op
  from jsonb_array_elements(
    public.phrase_operator_contract_v2()->'operators'
  )
  where value->>'build_strategy' =
        r.pattern->>'build_strategy'
  limit 1;

  v_registered := v_op is not null;

  select coalesce(
    jsonb_agg(
      distinct a->>'action'
      order by a->>'action'
    ),
    '[]'::jsonb
  )
  into v_actions
  from jsonb_array_elements(
    coalesce(r.actions, '[]'::jsonb)
  ) a;

  select coalesce(
    jsonb_agg(x),
    '[]'::jsonb
  )
  into v_unknown
  from jsonb_array_elements_text(v_actions) x
  where x not in (
    'create_phrase',
    'set_head'
  );

  if v_registered then
    for v_field in
      select value
      from jsonb_array_elements_text(
        v_op->'required_pattern_fields'
      )
    loop
      if not (r.pattern ? v_field) then
        v_fields_ok := false;
      end if;
    end loop;
  else
    v_fields_ok := false;
  end if;

  return jsonb_build_object(
    'version',
    'phrase-operator-validation-v2',

    'rule_id',
    r.id,

    'rule_code',
    r.code,

    'build_strategy',
    r.pattern->>'build_strategy',

    'phrase_type',
    r.pattern->>'phrase_type',

    'registered_operator',
    v_registered,

    'declared_actions',
    v_actions,

    'unsupported_actions',
    v_unknown,

    'required_fields_present',
    v_fields_ok,

    'valid',
    v_registered
      and v_fields_ok
      and jsonb_array_length(v_unknown) = 0
  );
end;
$function$
