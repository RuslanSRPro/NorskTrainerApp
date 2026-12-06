-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pattern jsonb
CREATE OR REPLACE FUNCTION public.validate_token_sequence_pattern(p_pattern jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare
  v_slots jsonb;
  v_slot jsonb;
  v_total_slots integer;
  v_unique_slots integer;
begin
  if p_pattern is null
     or jsonb_typeof(p_pattern) <> 'object'
  then
    return false;
  end if;

  -- В v1 pattern содержит только slots.
  if exists (
    select 1
    from jsonb_object_keys(p_pattern) as k(key)
    where key <> 'slots'
  ) then
    return false;
  end if;

  v_slots := p_pattern -> 'slots';

  if v_slots is null
     or jsonb_typeof(v_slots) <> 'array'
     or jsonb_array_length(v_slots) = 0
  then
    return false;
  end if;

  for v_slot in
    select value
    from jsonb_array_elements(v_slots)
  loop
    if not public.validate_token_sequence_slot(v_slot) then
      return false;
    end if;
  end loop;

  select
    count(*),
    count(distinct value ->> 'slot')
  into
    v_total_slots,
    v_unique_slots
  from jsonb_array_elements(v_slots);

  if v_total_slots <> v_unique_slots then
    return false;
  end if;

  return true;
end;
$function$
