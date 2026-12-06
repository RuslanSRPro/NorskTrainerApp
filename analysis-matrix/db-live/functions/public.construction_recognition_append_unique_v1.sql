-- live definition (pg_get_functiondef), overloads: 1

-- args: p_array jsonb, p_item jsonb
CREATE OR REPLACE FUNCTION public.construction_recognition_append_unique_v1(p_array jsonb, p_item jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
begin
  if p_item is null or jsonb_typeof(p_item)<>'object' then return coalesce(p_array,'[]'::jsonb); end if;
  if exists(select 1 from jsonb_array_elements(coalesce(p_array,'[]'::jsonb)) x where x->>'id'=p_item->>'id') then
    return coalesce(p_array,'[]'::jsonb);
  end if;
  return coalesce(p_array,'[]'::jsonb)||jsonb_build_array(p_item);
end;
$function$
