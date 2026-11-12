-- live definition (pg_get_functiondef), overloads: 

-- args: p_article_id bigint, p_dictionary_code text, p_lemma text, p_word_class text, p_payload jsonb
CREATE OR REPLACE FUNCTION public.save_ordbokene_article_cache(p_article_id bigint, p_dictionary_code text, p_lemma text, p_word_class text, p_payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin
  insert into public.ordbokene_article_cache (
    article_id,
    dictionary_code,
    lemma,
    word_class,
    payload,
    updated_at
  )
  values (
    p_article_id,
    p_dictionary_code,
    p_lemma,
    p_word_class,
    p_payload,
    now()
  )
  on conflict (
    article_id,
    dictionary_code
  )
  do update set
    lemma = excluded.lemma,
    word_class = excluded.word_class,
    payload = excluded.payload,
    updated_at = now();
end;
$function$
