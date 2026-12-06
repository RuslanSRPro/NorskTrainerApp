-- live definition (pg_get_functiondef), overloads: 1

-- args: p_features jsonb, p_required jsonb
CREATE OR REPLACE FUNCTION public.morph_features_compatible_v1(p_features jsonb, p_required jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  v_key text;
  v_req jsonb;
  v_have jsonb;
begin
  if coalesce(p_required,'{}'::jsonb)='{}'::jsonb then return true; end if;
  for v_key,v_req in select key,value from jsonb_each(coalesce(p_required,'{}'::jsonb)) loop
    v_have := coalesce(p_features,'{}'::jsonb)->v_key;
    -- Missing reading features are treated as underspecified, not contradictory.
    if v_have is null then continue; end if;
    if jsonb_typeof(v_req)='array' then
      if not exists(select 1 from jsonb_array_elements(v_req) x where x=v_have) then return false; end if;
    elsif v_have<>v_req then
      return false;
    end if;
  end loop;
  return true;
end;
$function$
