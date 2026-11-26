-- C-1123-44 (26.11): lighter problem-card calculation (end of analysis + the d10-problem-cards-refresh step).
-- Plans 752 / 748: d10_problem_cards_chunk_v2 spent most of its reads on two things:
--   1) missing_example: NOT EXISTS over entity_examples with "own example OR example of an expression of this card".
--      The OR cannot use an index: for every card WITHOUT an example the whole nb part of entity_examples is read
--      (3 cards = 3803 buffers; the refresh step reads 300 cards per call, ~20% of them without an example).
--      The same rows are already collected in the ex CTE (same filters, same two sources), so
--      missing_example = "ex has no sentence for the card". Same result, no extra read.
--   2) states: one OR over synonym_collection_state_v1 joined to the WHOLE expression_catalog (seq scan 4216 rows)
--      -> two index branches (lexeme state by key; expressions of the card by lexeme_id, then their state by key).
--      Ties of the same status are now resolved by the latest checked_at (was: undefined order).
-- chunk_v3 = chunk_v2 with these two changes. Before the switch the migration compares v2 and v3 on a sample of real
-- cards (cards without an example, with an example, with synonym states of lexemes and expressions, random cards);
-- on any difference it stops and nothing is switched. The switch replaces only the called name in the LIVE
-- d10_problem_cards_apply_v1 (everything else in it stays as it is). chunk_v2 stays (rollback below).
-- Rollback (one statement):
--   DO $r$ BEGIN EXECUTE replace(pg_get_functiondef('private.d10_problem_cards_apply_v1(uuid[])'::regprocedure),
--     'd10_problem_cards_chunk_v3', 'd10_problem_cards_chunk_v2'); END $r$;

CREATE OR REPLACE FUNCTION private.d10_problem_cards_chunk_v3(p_ids uuid[])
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
 coalesce(s.sentences,0) = 0 missing_example,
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
  -- C-1123-44: two index branches instead of one OR over the whole expression_catalog
  SELECT DISTINCT ON (card_id) card_id,state
  FROM (SELECT s.entity_id card_id, public.d10_synonym_entity_status_v1(s.entity_type,s.entity_id) state
   FROM private.synonym_collection_state_v1 s
   WHERE s.entity_type='lexeme' AND s.entity_id = ANY (p_ids)
   UNION ALL
   SELECT x.lexeme_id, public.d10_synonym_entity_status_v1(s.entity_type,s.entity_id)
   FROM public.expression_catalog x
   JOIN private.synonym_collection_state_v1 s ON s.entity_type='expression' AND s.entity_id=x.id
   WHERE x.lexeme_id = ANY (p_ids)) q
  WHERE card_id IS NOT NULL
  ORDER BY card_id,CASE state->>'status' WHEN 'error' THEN 0 WHEN 'waiting' THEN 1 WHEN 'deferred' THEN 2 ELSE 3 END,
   state->>'checked_at' DESC NULLS LAST
 ), ids AS (
  SELECT b.lexeme_id id FROM base b UNION SELECT card_id FROM states WHERE state->>'status' IN ('error','waiting','deferred')
 )
 SELECT l.id,l.lemma,l.pos,l.display_form,coalesce(l.homograph_key,''),
  coalesce(b.missing_translation,false),coalesce(b.missing_example,false),b.review_reason,coalesce(b.legacy,false),
  coalesce(b.deferred_by_policy,false),b.deferred_facets,s.state->>'status',(s.state->>'checked_at')::timestamptz,
  coalesce(b.no_translated_example,false),coalesce(b.untranslated_sentences,false)
 FROM ids JOIN public.lexemes l ON l.id=ids.id LEFT JOIN base b ON b.lexeme_id=l.id LEFT JOIN states s ON s.card_id=l.id
 WHERE coalesce(l.dictionary_status, 'active') <> 'excluded'
$function$;
REVOKE ALL ON FUNCTION private.d10_problem_cards_chunk_v3(uuid[]) FROM PUBLIC, anon, authenticated;

DO $c44$
DECLARE
  v_def text := pg_get_functiondef('private.d10_problem_cards_apply_v1(uuid[])'::regprocedure);
  v_ids uuid[];
  v_diff integer;
BEGIN
  IF position('d10_problem_cards_chunk_v3' IN v_def) > 0 THEN
    RAISE NOTICE 'C-1123-44: apply_v1 already uses chunk_v3 - nothing to switch';
    RETURN;
  END IF;
  IF position('d10_problem_cards_chunk_v2' IN v_def) = 0 THEN
    RAISE EXCEPTION 'C-1123-44: live d10_problem_cards_apply_v1 does not call chunk_v2 - nothing switched';
  END IF;

  -- sample of real cards
  SELECT coalesce(array_agg(DISTINCT id), '{}') INTO v_ids FROM (
    (SELECT c.lexeme_id id FROM private.d10_problem_cards_cache_v1 c WHERE c.missing_example ORDER BY md5(c.lexeme_id::text) LIMIT 12)
    UNION ALL
    (SELECT c.lexeme_id FROM private.d10_problem_cards_cache_v1 c WHERE NOT c.missing_example ORDER BY md5(c.lexeme_id::text) LIMIT 25)
    UNION ALL
    (SELECT x.lexeme_id FROM private.synonym_collection_state_v1 s
       JOIN public.expression_catalog x ON s.entity_type = 'expression' AND x.id = s.entity_id
     WHERE x.lexeme_id IS NOT NULL ORDER BY md5(s.entity_id::text) LIMIT 20)
    UNION ALL
    (SELECT s.entity_id FROM private.synonym_collection_state_v1 s WHERE s.entity_type = 'lexeme'
     ORDER BY md5(s.entity_id::text) LIMIT 20)
    UNION ALL
    (SELECT l.id FROM public.lexemes l ORDER BY md5(l.id::text) LIMIT 25)) q;

  WITH a AS (
    SELECT lexeme_id, lemma, pos, display_form, homograph_key, missing_translation, missing_example, review_reason,
      legacy, deferred_by_policy, deferred_facets,
      CASE synonym_status WHEN 'error' THEN 0 WHEN 'waiting' THEN 1 WHEN 'deferred' THEN 2 ELSE 3 END st,
      no_translated_example, untranslated_sentences
    FROM private.d10_problem_cards_chunk_v2(v_ids)),
  b AS (
    SELECT lexeme_id, lemma, pos, display_form, homograph_key, missing_translation, missing_example, review_reason,
      legacy, deferred_by_policy, deferred_facets,
      CASE synonym_status WHEN 'error' THEN 0 WHEN 'waiting' THEN 1 WHEN 'deferred' THEN 2 ELSE 3 END st,
      no_translated_example, untranslated_sentences
    FROM private.d10_problem_cards_chunk_v3(v_ids))
  SELECT count(*) INTO v_diff FROM ((SELECT * FROM a EXCEPT ALL SELECT * FROM b)
                                    UNION ALL (SELECT * FROM b EXCEPT ALL SELECT * FROM a)) d;

  IF v_diff > 0 THEN
    RAISE EXCEPTION 'C-1123-44: chunk_v3 differs from chunk_v2 (% differing rows, % sample cards) - nothing switched',
      v_diff, cardinality(v_ids);
  END IF;

  EXECUTE replace(v_def, 'd10_problem_cards_chunk_v2', 'd10_problem_cards_chunk_v3');
  RAISE NOTICE 'C-1123-44: v2 = v3 on % sample cards; apply_v1 now uses chunk_v3', cardinality(v_ids);
END
$c44$;
