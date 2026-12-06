-- live definition (pg_get_functiondef), overloads: 1

-- args: p_source text
CREATE OR REPLACE FUNCTION public.simplify_first_double_consonant_v1(p_source text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare i int; c text; prev text;
begin
 if p_source is null or length(p_source)<2 then return p_source; end if;
 for i in 2..length(p_source) loop
   prev:=substr(p_source,i-1,1); c:=substr(p_source,i,1);
   if c=prev and c ~ '[bcdfghjklmnpqrstvwxz]' then
     return left(p_source,i-1)||substr(p_source,i+1);
   end if;
 end loop;
 return p_source;
end;
$function$
