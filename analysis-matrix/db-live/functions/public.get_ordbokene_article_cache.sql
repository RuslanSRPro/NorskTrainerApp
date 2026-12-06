-- live definition (pg_get_functiondef), overloads: 1

-- args: p_article_id bigint, p_dictionary_code text
CREATE OR REPLACE FUNCTION public.get_ordbokene_article_cache(p_article_id bigint, p_dictionary_code text)
 RETURNS TABLE(payload jsonb)
 LANGUAGE sql
 SECURITY DEFINER
AS $function$
  select payload
  from public.ordbokene_article_cache
  where article_id = p_article_id
    and dictionary_code = p_dictionary_code;
$function$
