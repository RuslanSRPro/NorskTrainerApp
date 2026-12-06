-- live definition (pg_get_functiondef), overloads: 1

-- args: p_article_id bigint, p_dictionary_code text, p_lemma text, p_word_class text, p_payload jsonb
CREATE OR REPLACE FUNCTION public.save_ordbokene_article_cache(p_article_id bigint, p_dictionary_code text, p_lemma text, p_word_class text, p_payload jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
 INSERT INTO public.ordbokene_article_cache
 (article_id,dictionary_code,lemma,word_class,payload,fetched_at,updated_at)
 VALUES (p_article_id,p_dictionary_code,p_lemma,p_word_class,p_payload,now(),now())
 ON CONFLICT(article_id,dictionary_code) DO UPDATE SET
 lemma=excluded.lemma,word_class=excluded.word_class,payload=excluded.payload,
 fetched_at=excluded.fetched_at,updated_at=excluded.updated_at;
END $function$
