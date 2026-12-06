-- live definition (pg_get_functiondef), overloads: 1

-- args: p_source text, p_pattern jsonb
CREATE OR REPLACE FUNCTION public.apply_morph_string_operation_v1(p_source text, p_pattern jsonb)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare op text:=p_pattern->>'morph_operation'; suffix text:=coalesce(p_pattern->>'suffix',''); endings jsonb:=coalesce(p_pattern->'source_endings','[]'::jsonb); e text;
begin
 if p_source is null then return null; end if;
 if op='append_tt_to_final_vowel' then
   if p_source ~ '[aeiouyæøå]$' then return p_source||'tt'; end if;
 elsif op='double_final_m_then_suffix_e' then
   if right(p_source,1)='m' then return p_source||'me'; end if;
 elsif op='delete_penultimate_e_then_suffix' then
   select value#>>'{}' into e from jsonb_array_elements(endings) where p_source like '%'||(value#>>'{}') order by length(value#>>'{}') desc limit 1;
   if e is not null and length(e)=2 and substr(e,1,1)='e' then return left(p_source,length(p_source)-2)||right(e,1)||suffix; end if;
 elsif op='append_suffix' then
   return p_source||suffix;
 elsif op='delete_final_e_then_suffix' then
   if right(p_source,1)='e' then return left(p_source,length(p_source)-1)||suffix; end if;
 elsif op='simplify_first_double_consonant' then
   return public.simplify_first_double_consonant_v1(p_source);
 end if;
 return null;
end;
$function$
