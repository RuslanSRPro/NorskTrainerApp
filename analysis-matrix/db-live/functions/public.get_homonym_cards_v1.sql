-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ids uuid[]
CREATE OR REPLACE FUNCTION public.get_homonym_cards_v1(p_ids uuid[])
 RETURNS TABLE(id uuid, lemma text, pos text, translation_ua text, translation_en text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 WITH cards AS MATERIALIZED (SELECT l.id,l.lemma,l.pos FROM public.lexemes l
  WHERE l.id=ANY(coalesce(p_ids,'{}'::uuid[])) AND coalesce(l.pos,'')<>'expression'
   AND coalesce(l.dictionary_status,'')<>'excluded'),
 tr AS MATERIALIZED (SELECT * FROM public.get_canonical_lexeme_translations_v1(
  (SELECT coalesce(array_agg(id),'{}'::uuid[]) FROM cards)))
 SELECT c.id,c.lemma,c.pos,max(t.translation) FILTER(WHERE t.language_code='uk'),
  max(t.translation) FILTER(WHERE t.language_code='en')
 FROM cards c LEFT JOIN tr t ON t.lexeme_id=c.id GROUP BY c.id,c.lemma,c.pos
$function$
