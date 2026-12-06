-- live definition (pg_get_functiondef), overloads: 1

-- args: p_left_features jsonb, p_right_features jsonb
CREATE OR REPLACE FUNCTION public.morph_agreement_unifies_v1(p_left_features jsonb, p_right_features jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  lnum text:=p_left_features->>'Number'; rnum text:=p_right_features->>'Number';
  ldef text:=p_left_features->>'Definite'; rdef text:=p_right_features->>'Definite';
  lgen text:=coalesce(p_left_features->>'AgreementGender',p_left_features->>'Gender');
  rgen text:=coalesce(p_right_features->>'AgreementGender',p_right_features->>'Gender');
begin
  if lnum is not null and rnum is not null and lnum<>rnum then return false; end if;
  if ldef is not null and rdef is not null and ldef<>rdef then return false; end if;
  if coalesce(lnum,rnum)<>'Plur' and lgen is not null and rgen is not null and lgen<>rgen then return false; end if;
  return true;
end;
$function$
