-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION public.tokenize_text_structural_v2(p_text text)
 RETURNS TABLE(token_index integer, token text, normalized_token text, source_token_index integer, token_type text, start_char integer, end_char integer)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select
    row_number() over (order by t.token_index)::integer as token_index,
    t.surface as token,
    t.normalized_token,
    t.token_index as source_token_index,
    t.token_type,
    t.start_char,
    t.end_char
  from public.tokenize_text_v2(p_text) t
  where t.token_type in ('word','number')
  order by t.token_index;
$function$
