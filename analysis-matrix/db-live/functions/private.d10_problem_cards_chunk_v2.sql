-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ids uuid[]
CREATE OR REPLACE FUNCTION private.d10_problem_cards_chunk_v2(p_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, lemma text, pos text, display_form text, homograph_key text, missing_translation boolean, missing_example boolean, review_reason text, legacy boolean, deferred_by_policy boolean, deferred_facets text[], synonym_status text, synonym_checked_at timestamp with time zone, no_translated_example boolean, untranslated_sentences boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
WITH learning AS MATERIALIZED (SELECT l.* FROM public.lexemes l
 WHERE l.id = ANY (p_ids) AND coalesce(l.dictionary_status, 'active') <> 'excluded'),
 translated AS MATERIALIZED (
 SELECT t.lexeme_id,bool_or(t.language_code='uk') uk,bool_or(t.language_code='en') en
 FROM public.get_canonical_lexeme_translations_v1((SELECT coalesce(array_agg(id),'{}'::uuid[]) FROM learning)) t
 WHERE nullif(btrim(t.translation),'') IS NOT NULL GROUP BY t.lexeme_id),
 ex AS MATERIALIZED (
 SELECT q.card_id, lower(btrim(regexp_replace(q.example_text,'[[:space:]]+',' ','g'))) norm,
   bool_or(coalesce(q.translation_uk,'') ~ '[[:alpha:]]') any_uk
 FROM (
   SELECT e.lexeme_id card_id, e.example_text, e.translation_uk
   FROM public.entity_examples e
   WHERE e.lexeme_id IN (SELECT id FROM learning) AND e.expression_id IS NULL AND e.language_code='nb'
     AND e.example_text ~ '[[:alpha:]]' AND e.example_text !~* '^[[:space:]]*(https?://|<)'
   UNION ALL
   SELECT x.lexeme_id, e.example_text, e.translation_uk
   FROM public.entity_examples e JOIN public.expression_catalog x ON x.id = e.expression_id
   WHERE x.lexeme_id IN (SELECT id FROM learning) AND e.language_code='nb'
     AND e.example_text ~ '[[:alpha:]]' AND e.example_text !~* '^[[:space:]]*(https?://|<)') q
 GROUP BY 1, 2),
 cards AS MATERIALIZED (
 SELECT l.*,NOT(coalesce(tr.uk,false) AND coalesce(tr.en,false)) missing_translation,
 NOT EXISTS(SELECT 1 FROM public.entity_examples e WHERE e.language_code='nb'
 AND e.example_text ~ '[[:alpha:]]' AND e.example_text !~* '^[[:space:]]*(https?://|<)'
 AND ((e.lexeme_id=l.id AND e.expression_id IS NULL) OR EXISTS(
 SELECT 1 FROM public.expression_catalog x WHERE x.id=e.expression_id AND x.lexeme_id=l.id))) missing_example,
 coalesce(s.sentences,0) > 0 AND coalesce(s.ok_sentences,0) = 0 no_translated_example,
 coalesce(s.ok_sentences,0) > 0 AND coalesce(s.sentences,0) > coalesce(s.ok_sentences,0) untranslated_sentences
 FROM learning l LEFT JOIN translated tr ON tr.lexeme_id=l.id
 LEFT JOIN (SELECT card_id, count(*) sentences, count(*) FILTER (WHERE any_uk) ok_sentences FROM ex GROUP BY card_id) s
   ON s.card_id=l.id),
 base AS MATERIALIZED (
 SELECT c.id lexeme_id,c.lemma,c.pos,c.display_form,coalesce(c.homograph_key,'') homograph_key,
 c.missing_translation,c.missing_example,r.reason review_reason,coalesce(c.pos,'unknown')='unknown' legacy,
 d.lexeme_id IS NOT NULL deferred_by_policy,d.facets deferred_facets,
 c.no_translated_example,c.untranslated_sentences
 FROM cards c LEFT JOIN private.d10_ai_review_rejections_v1 r ON r.lexeme_id=c.id
 LEFT JOIN private.d10_deferred_enrichment_v1 d ON d.lexeme_id=c.id
 WHERE c.missing_translation OR c.missing_example OR d.lexeme_id IS NOT NULL
    OR c.no_translated_example OR c.untranslated_sentences),
 states AS MATERIALIZED (
  SELECT DISTINCT ON (card_id) card_id,state
  FROM (SELECT CASE WHEN s.entity_type='lexeme' THEN s.entity_id ELSE x.lexeme_id END card_id,
     public.d10_synonym_entity_status_v1(s.entity_type,s.entity_id) state
   FROM private.synonym_collection_state_v1 s
   LEFT JOIN public.expression_catalog x ON s.entity_type='expression' AND x.id=s.entity_id
   WHERE (s.entity_type='lexeme' AND s.entity_id = ANY (p_ids))
      OR (s.entity_type='expression' AND x.lexeme_id = ANY (p_ids))) q
  WHERE card_id IS NOT NULL ORDER BY card_id,CASE state->>'status' WHEN 'error' THEN 0 WHEN 'waiting' THEN 1 WHEN 'deferred' THEN 2 ELSE 3 END
 ), ids AS (
  SELECT b.lexeme_id id FROM base b UNION SELECT card_id FROM states WHERE state->>'status' IN ('error','waiting','deferred')
 )
 SELECT l.id,l.lemma,l.pos,l.display_form,coalesce(l.homograph_key,''),
  coalesce(b.missing_translation,false),coalesce(b.missing_example,false),b.review_reason,coalesce(b.legacy,false),
  coalesce(b.deferred_by_policy,false),b.deferred_facets,s.state->>'status',(s.state->>'checked_at')::timestamptz,
  coalesce(b.no_translated_example,false),coalesce(b.untranslated_sentences,false)
 FROM ids JOIN public.lexemes l ON l.id=ids.id LEFT JOIN base b ON b.lexeme_id=l.id LEFT JOIN states s ON s.card_id=l.id
 WHERE coalesce(l.dictionary_status, 'active') <> 'excluded'
$function$
