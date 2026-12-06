-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION public.tokenize_text_simple(p_text text)
 RETURNS TABLE(token_index integer, token text, normalized_token text)
 LANGUAGE sql
 STABLE
AS $function$
  select
    row_number() over ()::integer as token_index,
    raw_token as token,
    normalize_text_match(
      regexp_replace(raw_token, '[.,!?;:()"«»]', '', 'g')
    ) as normalized_token
  from regexp_split_to_table(coalesce(p_text, ''), '\\s+') as raw_token
  where trim(raw_token) <> '';
$function$
