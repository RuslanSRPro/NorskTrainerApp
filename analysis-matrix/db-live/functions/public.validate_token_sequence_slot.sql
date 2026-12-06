-- live definition (pg_get_functiondef), overloads: 1

-- args: p_slot jsonb
CREATE OR REPLACE FUNCTION public.validate_token_sequence_slot(p_slot jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare
  v_allowed_keys constant text[] := array[
    'slot',
    'token',
    'token_role',
    'lemma',
    'lexical_class',
    'pos',
    'form_type',
    'optional',
    'min_gap',
    'max_gap',
    'forbidden_previous_token',
    'forbidden_next_token'
  ];

  v_key text;
begin
  if p_slot is null
     or jsonb_typeof(p_slot) <> 'object'
  then
    return false;
  end if;

  -- У каждого slot должно быть имя.
  if nullif(btrim(p_slot ->> 'slot'), '') is null then
    return false;
  end if;

  -- Должно быть хотя бы одно условие сопоставления.
  if not (
    p_slot ? 'token'
    or p_slot ? 'lemma'
    or p_slot ? 'lexical_class'
    or p_slot ? 'pos'
    or p_slot ? 'form_type'
    or p_slot ? 'token_role'
  ) then
    return false;
  end if;

  -- Не разрешаем неизвестные поля.
  for v_key in
    select jsonb_object_keys(p_slot)
  loop
    if not (v_key = any(v_allowed_keys)) then
      return false;
    end if;
  end loop;

  -- optional должен быть boolean.
  if p_slot ? 'optional'
     and jsonb_typeof(p_slot -> 'optional') <> 'boolean'
  then
    return false;
  end if;

  -- min_gap/max_gap должны быть целыми числами >= 0.
  if p_slot ? 'min_gap' then
    if jsonb_typeof(p_slot -> 'min_gap') <> 'number' then
      return false;
    end if;

    begin
      if (p_slot ->> 'min_gap')::integer < 0 then
        return false;
      end if;
    exception
      when others then
        return false;
    end;
  end if;

  if p_slot ? 'max_gap' then
    if jsonb_typeof(p_slot -> 'max_gap') <> 'number' then
      return false;
    end if;

    begin
      if (p_slot ->> 'max_gap')::integer < 0 then
        return false;
      end if;
    exception
      when others then
        return false;
    end;
  end if;

  if p_slot ? 'min_gap'
     and p_slot ? 'max_gap'
  then
    begin
      if (p_slot ->> 'min_gap')::integer
         > (p_slot ->> 'max_gap')::integer
      then
        return false;
      end if;
    exception
      when others then
        return false;
    end;
  end if;

  return true;
end;
$function$
