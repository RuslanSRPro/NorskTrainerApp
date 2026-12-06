-- live definition (pg_get_functiondef), overloads: 1

-- args: p_id uuid
CREATE OR REPLACE FUNCTION private.d10_identity_own_records_v2(p_id uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 SELECT coalesce(array_agg(DISTINCT k ORDER BY k),'{}') FROM (
  SELECT 'Ordbokene:'||x AS k FROM unnest(private.d10_card_own_articles_v1(p_id)) x
  UNION SELECT 'NAOB:'||lower(c.slug) FROM private.d10_naob_homograph_cards_v1 c
   WHERE c.card_lexeme_id=p_id AND c.decision IN ('main_article','r9_card')
  UNION SELECT 'Lexin:'||t.source_entry_id FROM public.entity_translations t JOIN public.lexemes l ON l.id=t.lexeme_id
   WHERE t.lexeme_id=p_id AND t.expression_id IS NULL AND t.source='lexin' AND t.source_entry_id IS NOT NULL AND t.source_pos=l.pos
 ) q;
$function$
