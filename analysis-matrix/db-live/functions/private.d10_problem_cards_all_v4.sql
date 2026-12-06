-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_problem_cards_all_v4()
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, display_form text, homograph_key text, missing_translation boolean, missing_example boolean, review_reason text, legacy boolean, deferred_by_policy boolean, deferred_facets text[], synonym_status text, synonym_checked_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
WITH learning AS MATERIALIZED (SELECT l.* FROM public.lexemes l
 WHERE l.is_learning_lexeme OR EXISTS(SELECT 1 FROM public.expression_catalog x WHERE x.lexeme_id=l.id)),
 translated AS MATERIALIZED (
 SELECT t.lexeme_id,bool_or(t.language_code='uk') uk,bool_or(t.language_code='en') en
 FROM public.get_canonical_lexeme_translations_v1((SELECT coalesce(array_agg(id),'{}'::uuid[]) FROM learning)) t
 WHERE nullif(btrim(t.translation),'') IS NOT NULL GROUP BY t.lexeme_id),
 cards AS MATERIALIZED (
 SELECT l.*,NOT(coalesce(tr.uk,false) AND coalesce(tr.en,false)) missing_translation,
 NOT EXISTS(SELECT 1 FROM public.entity_examples e WHERE e.language_code='nb'
 AND e.example_text ~ '[[:alpha:]]' AND e.example_text !~* '^[[:space:]]*(https?://|<)'
 AND ((e.lexeme_id=l.id AND e.expression_id IS NULL) OR EXISTS(
 SELECT 1 FROM public.expression_catalog x WHERE x.id=e.expression_id AND x.lexeme_id=l.id))) missing_example
 FROM learning l LEFT JOIN translated tr ON tr.lexeme_id=l.id),
 base AS MATERIALIZED (
 SELECT c.id lexeme_id,c.lemma,c.pos,c.display_form,coalesce(c.homograph_key,'') homograph_key,
 c.missing_translation,c.missing_example,coalesce(r.reason,lr.reason) review_reason,coalesce(c.pos,'unknown')='unknown' legacy,
 d.lexeme_id IS NOT NULL deferred_by_policy,d.facets deferred_facets
 FROM cards c LEFT JOIN private.d10_ai_review_rejections_v1 r ON r.lexeme_id=c.id
 LEFT JOIN private.d10_lexin_r9_review_v1 lr ON lr.lexeme_id=c.id
 LEFT JOIN private.d10_deferred_enrichment_v1 d ON d.lexeme_id=c.id
 WHERE c.missing_translation OR c.missing_example OR d.lexeme_id IS NOT NULL OR r.lexeme_id IS NOT NULL OR lr.lexeme_id IS NOT NULL),
 states AS MATERIALIZED (
  SELECT DISTINCT ON (card_id) card_id,state
  FROM (SELECT CASE WHEN s.entity_type='lexeme' THEN s.entity_id ELSE x.lexeme_id END card_id,
     public.d10_synonym_entity_status_v1(s.entity_type,s.entity_id) state
   FROM private.synonym_collection_state_v1 s
   LEFT JOIN public.expression_catalog x ON s.entity_type='expression' AND x.id=s.entity_id) q
  WHERE card_id IS NOT NULL ORDER BY card_id,CASE state->>'status' WHEN 'error' THEN 0 WHEN 'waiting' THEN 1 WHEN 'deferred' THEN 2 ELSE 3 END
 ), ids AS (
  SELECT b.lexeme_id id FROM base b UNION SELECT card_id FROM states WHERE state->>'status' IN ('error','waiting','deferred')
 )
 SELECT l.id,l.lemma,l.pos,l.display_form,coalesce(l.homograph_key,''),
  coalesce(b.missing_translation,false),coalesce(b.missing_example,false),b.review_reason,coalesce(b.legacy,false),
  coalesce(b.deferred_by_policy,false),b.deferred_facets,s.state->>'status',(s.state->>'checked_at')::timestamptz
 FROM ids JOIN public.lexemes l ON l.id=ids.id LEFT JOIN base b ON b.lexeme_id=l.id LEFT JOIN states s ON s.card_id=l.id
 ORDER BY coalesce(b.missing_translation,false) DESC,(s.state->>'status'='error') DESC NULLS LAST,l.lemma,l.id

$function$
