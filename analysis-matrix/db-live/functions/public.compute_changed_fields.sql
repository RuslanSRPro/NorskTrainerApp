-- live definition (pg_get_functiondef), overloads: 1

-- args: p_old jsonb, p_new jsonb
CREATE OR REPLACE FUNCTION public.compute_changed_fields(p_old jsonb, p_new jsonb)
 RETURNS text[]
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare
  v_key text;
  v_changed text[] := '{}';
begin
  for v_key in
    select key
    from (
      select jsonb_object_keys(coalesce(p_old, '{}'::jsonb)) as key
      union
      select jsonb_object_keys(coalesce(p_new, '{}'::jsonb)) as key
    ) s
  loop
    if v_key in ('created_at', 'updated_at') then
      continue;
    end if;

    if coalesce(p_old -> v_key, 'null'::jsonb) is distinct from coalesce(p_new -> v_key, 'null'::jsonb) then
      v_changed := array_append(v_changed, v_key);
    end if;
  end loop;

  return v_changed;
end;
$function$
