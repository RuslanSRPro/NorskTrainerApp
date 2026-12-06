-- live definition (pg_get_functiondef), overloads: 1

-- args: p_type text, p_id uuid
CREATE OR REPLACE FUNCTION private.synonym_card_translations_v1(p_type text, p_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH card AS (SELECT CASE WHEN p_type = 'expression' THEN (SELECT x.lexeme_id FROM public.expression_catalog x WHERE x.id = p_id) ELSE p_id END AS id),
  tr AS (SELECT t.language_code, string_agg(t.translation, ', ') AS s
         FROM card, public.get_canonical_lexeme_translations_v1(CASE WHEN card.id IS NULL THEN '{}'::uuid[] ELSE ARRAY[card.id] END) t
         GROUP BY t.language_code)
  SELECT jsonb_build_object(
    'uk', to_jsonb(private.synonym_tr_list_v1((SELECT s FROM tr WHERE language_code = 'uk'))),
    'en', to_jsonb(private.synonym_tr_list_v1((SELECT s FROM tr WHERE language_code = 'en'))),
    'card', (SELECT id FROM card));
$function$
