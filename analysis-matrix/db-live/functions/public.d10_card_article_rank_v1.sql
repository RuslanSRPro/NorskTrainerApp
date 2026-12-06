-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid, p_verification_evidence jsonb
CREATE OR REPLACE FUNCTION public.d10_card_article_rank_v1(p_lexeme_id uuid, p_verification_evidence jsonb)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH card AS (SELECT public.d10_lexeme_article_ids_v1(p_lexeme_id) AS ids),
  ev AS (
    SELECT coalesce(array_agg(x::bigint), '{}'::bigint[]) AS ids
    FROM jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(p_verification_evidence->'Ordbokene'->'evidence'->'raw_preview'->'article_ids') = 'array'
           THEN p_verification_evidence->'Ordbokene'->'evidence'->'raw_preview'->'article_ids'
           ELSE '[]'::jsonb END) x
    WHERE x ~ '^[1-9][0-9]*$'
  )
  SELECT CASE
    WHEN cardinality(card.ids) > 0 AND card.ids && ev.ids THEN 0
    WHEN cardinality(card.ids) = 0 THEN 1
    ELSE 2 END
  FROM card, ev;
$function$
