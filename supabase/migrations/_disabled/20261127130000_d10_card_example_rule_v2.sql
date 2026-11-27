-- 20261127130000_d10_card_example_rule_v2 (C-1127, 27.11.2026, agreed with the external review)
-- One rule for "the example of this card", for the card / reading list (get_canonical_lexeme_examples_v1 through
-- private.d10_canonical_examples_v2), Lexeme360 (get_lexeme360_examples_v1, card ids), the AI example prune and the
-- workers (d10_card_example_state_v1 -> ai-enrichment "example present" / "candidate").
-- Found (external review + code, 27.11): among the remaining candidates "has a Ukrainian sentence" came BEFORE the
-- sense, so a translated example of unknown sense beat the card's own example (frisk «здоровий» shown with «friske
-- grønnsaker - свіжі овочі»); Lexeme360 had no sense rule at all; the enrichment counted ANY translated non-AI example
-- as present (another entry -> the card stayed without example; unknown sense -> shown unchecked).
-- Sense classes against the card's shown translation (d10_card_translation_basis_v1):
--   own     - manual; a sense reference on both sides that agrees (the finest address first, also inside one Lexin
--             entry); the same Lexin entry; an accepted AI example made for the card's translation; a card without a
--             shown translation (nothing to compare);
--   checked - no address, but card_sense_check accepted THIS pair (Norwegian + Ukrainian sentence) for THIS card
--             translation and sense;   refused - card_sense_check refused it for this card (good elsewhere);
--   other   - another sense established;   unknown - nothing known: never shown, a candidate for the review.
-- Shown: own with translation, then checked with translation, then the own Norwegian original (step 12 translates
-- it). Then source (manual, Lexin, other, AI), accepted AI, newest. Up to 3 per card for Lexeme360, one for the card.
-- v2: v1 compared old and new choice for EVERY card with examples inside the migration and ran over the SQL editor's
-- time limit (preview 783 timed out). Now the effect is measured on a sample of 300 cards: 200 of the class that can
-- change (a translated non-AI example without a sense address) and 100 others. The rule itself is unchanged.
-- Rollback: re-run part 2 of 20261126140000 (private.d10_canonical_examples_v2) and get_lexeme360_examples_v1 of
-- 20261123200000; drop private.d10_card_example_candidates_v1 / public.d10_card_example_state_v1.
SET lock_timeout = '5s';
BEGIN;
SET LOCAL statement_timeout = '110s';

DO $guard$
BEGIN
  IF position('C-1123-48: another sense is never shown' IN pg_get_functiondef('private.d10_canonical_examples_v2(uuid[])'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'C-1127: private.d10_canonical_examples_v2 is not the C-1123-48 version - nothing changed';
  END IF;
  IF position('owner_has_translated' IN pg_get_functiondef('public.get_lexeme360_examples_v1(uuid[], uuid[])'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'C-1127: get_lexeme360_examples_v1 is not the 20261123200000 version - nothing changed';
  END IF;
END
$guard$;

-- what every card shows NOW (for the effect summary at the end)
CREATE TEMP TABLE c1127_old ON COMMIT DROP AS SELECT * FROM private.d10_canonical_examples_v2('{}'::uuid[]) WHERE false;
DO $old$
DECLARE v_ids uuid[]; v_all uuid[];
BEGIN
  -- the sample: 200 cards with a translated non-AI example without a sense address (the class that can change) and
  -- 100 other cards with examples; a fixed order (md5 of the id), so the preview and the migration see the same cards
  CREATE TEMP TABLE c1127_cards ON COMMIT DROP AS
    SELECT coalesce(e.lexeme_id, x.lexeme_id) id,
      bool_or(e.source <> 'ai_fallback' AND coalesce(e.translation_uk, '') ~ '[[:alpha:]]'
              AND e.enrichment_evidence->>'sense_ref' IS NULL) risky
    FROM public.entity_examples e LEFT JOIN public.expression_catalog x ON x.id = e.expression_id AND e.lexeme_id IS NULL
    WHERE e.language_code = 'nb' AND coalesce(e.lexeme_id, x.lexeme_id) IS NOT NULL
    GROUP BY 1;
  SELECT coalesce(array_agg(s.id), '{}') INTO v_all FROM (
    (SELECT id FROM c1127_cards WHERE risky ORDER BY md5(id::text) LIMIT 200)
    UNION ALL (SELECT id FROM c1127_cards WHERE NOT risky ORDER BY md5(id::text) LIMIT 100)) s;
  CREATE TEMP TABLE c1127_size ON COMMIT DROP AS
    SELECT count(*) FILTER (WHERE risky) risky_cards, count(*) all_cards FROM c1127_cards;
  FOR i IN 0 .. (coalesce(cardinality(v_all), 0) - 1) / 200 LOOP
    v_ids := v_all[i * 200 + 1 : i * 200 + 200];
    INSERT INTO c1127_old SELECT * FROM private.d10_canonical_examples_v2(v_ids);
  END LOOP;
  CREATE TEMP TABLE c1127_ids ON COMMIT DROP AS SELECT unnest(v_all) id;
END
$old$;

-- the rule: every Norwegian example of a card with its sense class against the card's translation basis
CREATE OR REPLACE FUNCTION private.d10_card_example_candidates_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text,
   source text, enrichment_evidence jsonb, updated_at timestamptz, translated boolean, sense_class text,
   display_priority integer, basis_value text, basis_sense_ref text)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $f$
  WITH basis_all AS MATERIALIZED (SELECT * FROM public.d10_card_translation_basis_v1(p_lexeme_ids))
  SELECT scoped.id::uuid, c.id::uuid, c.expression_id::uuid, c.language_code::text, c.example_text::text, c.translation_uk::text,
    c.source::text, c.enrichment_evidence::jsonb, c.updated_at, c.translated, c.sense_class,
    CASE WHEN c.sense_class = 'own' AND c.translated THEN 0
         WHEN c.sense_class = 'checked' AND c.translated THEN 1
         WHEN c.sense_class = 'own' THEN 2 END,
    basis.value, basis.sense_ref
  FROM (SELECT DISTINCT u.id FROM unnest(p_lexeme_ids) AS u(id)) requested
  JOIN public.lexemes scoped ON scoped.id = requested.id
  LEFT JOIN LATERAL (
    SELECT b.* FROM basis_all b WHERE b.lexeme_id = scoped.id
    ORDER BY CASE b.language_code WHEN 'uk' THEN 0 ELSE 1 END LIMIT 1
  ) basis ON true
  JOIN LATERAL (
    SELECT e.*,
      coalesce(e.translation_uk ~ '[[:alpha:]]' AND e.translation_uk !~* '^[[:space:]]*(https?://|<)', false) AS translated,
      CASE
        -- a manually verified example is the card's own
        WHEN e.source = 'manual_verified' THEN 'own'
        -- a card without a shown translation: nothing to compare with (the example stands alone, as before)
        WHEN basis.value IS NULL THEN 'own'
        -- the finest address first: a sense reference on both sides decides (also inside one Lexin entry)
        WHEN basis.sense_ref IS NOT NULL AND r.ref IS NOT NULL
             AND (e.source <> 'ai_fallback' OR e.enrichment_evidence->'review'->>'status' = 'accepted')
          THEN CASE WHEN r.ref = basis.sense_ref THEN 'own' ELSE 'other' END
        -- a Lexin translation of the card and a Lexin example: the same entry
        WHEN basis.source = 'lexin' AND basis.entry_id IS NOT NULL AND e.source = 'lexin'
          THEN CASE WHEN e.source_entry_id::text = basis.entry_id THEN 'own' ELSE 'other' END
        -- an accepted AI example made for the card's shown translation
        WHEN e.source = 'ai_fallback' AND e.enrichment_evidence->'review'->>'status' = 'accepted'
             AND e.enrichment_evidence #>> ARRAY['review','approved_proposal','answer',
                   CASE basis.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END,'0'] = basis.value THEN 'own'
        -- no address: the stored check of THIS pair against THIS card translation and sense
        WHEN e.enrichment_evidence->'card_sense_check'->>'card_translation' = basis.value
             AND coalesce(e.enrichment_evidence->'card_sense_check'->>'card_sense_ref', '') = coalesce(basis.sense_ref, '')
             AND btrim(e.enrichment_evidence->'card_sense_check'->>'example_nb') = btrim(e.example_text)
             AND btrim(coalesce(e.enrichment_evidence->'card_sense_check'->>'translation_uk', '')) = btrim(coalesce(e.translation_uk, ''))
          THEN CASE e.enrichment_evidence->'card_sense_check'->>'status' WHEN 'accepted' THEN 'checked'
                    WHEN 'refused' THEN 'refused' ELSE 'unknown' END
        ELSE 'unknown'
      END AS sense_class
    FROM public.entity_examples e
    CROSS JOIN LATERAL (SELECT coalesce(e.enrichment_evidence->>'sense_ref',
      e.enrichment_evidence #>> '{review,approved_proposal,answer,sense_refs,0}') AS ref) r
    WHERE ((e.lexeme_id = scoped.id AND e.expression_id IS NULL)
      OR (e.expression_id IS NOT NULL AND e.lexeme_id IS NULL AND EXISTS (SELECT 1 FROM public.expression_catalog x
          WHERE x.id = e.expression_id AND x.lexeme_id = scoped.id)))
      AND e.language_code = 'nb' AND e.example_text ~ '[[:alpha:]]'
      AND e.example_text !~* '^[[:space:]]*(https?://|<)'
  ) c ON true
$f$;
REVOKE ALL ON FUNCTION private.d10_card_example_candidates_v1(uuid[]) FROM PUBLIC, anon, authenticated;

-- the shown example (card / reading list; prune): the first displayable one
CREATE OR REPLACE FUNCTION private.d10_canonical_examples_v2(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $f$
  SELECT DISTINCT ON (c.lexeme_id) c.lexeme_id, c.id, c.expression_id, c.language_code, c.example_text, c.translation_uk, c.source, c.enrichment_evidence
  FROM private.d10_card_example_candidates_v1(p_lexeme_ids) c
  WHERE c.display_priority IS NOT NULL
  ORDER BY c.lexeme_id, c.display_priority,
    CASE c.source WHEN 'manual_verified' THEN -10 WHEN 'lexin' THEN 0 WHEN 'ai_fallback' THEN 10 ELSE 1 END,
    CASE WHEN c.source = 'ai_fallback' AND c.enrichment_evidence->'review'->>'status' = 'accepted' THEN 0 ELSE 1 END,
    c.updated_at DESC NULLS LAST, c.id
$f$;
REVOKE ALL ON FUNCTION private.d10_canonical_examples_v2(uuid[]) FROM PUBLIC, anon, authenticated;

-- the workers' view of the same rule (service role only)
CREATE OR REPLACE FUNCTION public.d10_card_example_state_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, sense_class text, translated boolean, display_priority integer, basis_value text, basis_sense_ref text)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $f$
  SELECT c.lexeme_id, c.id, c.sense_class, c.translated, c.display_priority, c.basis_value, c.basis_sense_ref
  FROM private.d10_card_example_candidates_v1(p_lexeme_ids[1:200]) c
$f$;
REVOKE ALL ON FUNCTION public.d10_card_example_state_v1(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_card_example_state_v1(uuid[]) TO service_role;

-- Lexeme360: the same rule, up to 3 examples per card (one per sentence); requested expression ids keep the earlier
-- order (the app asks by card ids only)
CREATE OR REPLACE FUNCTION public.get_lexeme360_examples_v1(p_lexeme_ids uuid[] DEFAULT '{}'::uuid[], p_expression_ids uuid[] DEFAULT '{}'::uuid[])
 RETURNS TABLE(lexeme_id uuid, expression_id uuid, id uuid, example_text text, translation_uk text, source text, cefr_level text, enrichment_evidence jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $function$
  -- C-1127: card ids by the card example rule (private.d10_card_example_candidates_v1)
  WITH lex AS (
    SELECT c.*, lower(btrim(regexp_replace(c.example_text, '[[:space:]]+', ' ', 'g'))) AS norm,
      CASE c.source WHEN 'manual_verified' THEN -10 WHEN 'lexin' THEN 0 WHEN 'ai_fallback' THEN 10 ELSE 1 END AS src,
      CASE WHEN c.source = 'ai_fallback' AND c.enrichment_evidence->'review'->>'status' = 'accepted' THEN 0 ELSE 1 END AS acc
    FROM private.d10_card_example_candidates_v1(ARRAY(SELECT DISTINCT u FROM unnest(coalesce(p_lexeme_ids, '{}'::uuid[])) u)) c
    WHERE c.display_priority IS NOT NULL
  ), lex_one AS (
    SELECT l.*, row_number() OVER (PARTITION BY l.lexeme_id, l.norm ORDER BY l.display_priority, l.src, l.acc, l.updated_at DESC NULLS LAST, l.id) AS sr
    FROM lex l
  ), lex_top AS (
    SELECT o.*, row_number() OVER (PARTITION BY o.lexeme_id ORDER BY o.display_priority, o.src, o.acc, o.updated_at DESC NULLS LAST, o.id) AS rk
    FROM lex_one o WHERE o.sr = 1
  ), requested_expressions AS (
    SELECT DISTINCT id FROM unnest(coalesce(p_expression_ids, '{}'::uuid[])) id
  ), ex_rows AS (
    SELECT coalesce(e.lexeme_id, mapped.lexeme_id) AS resolved_lexeme_id,
      e.expression_id, e.id, e.example_text, e.translation_uk, e.source, NULL::text AS cefr_level, e.enrichment_evidence,
      e.updated_at, lower(btrim(regexp_replace(e.example_text, '[[:space:]]+', ' ', 'g'))) AS norm,
      CASE
        WHEN coalesce(e.translation_uk, '') !~ '[[:alpha:]]' THEN 9
        WHEN e.expression_id IS NOT NULL AND e.source = 'lexin' AND e.enrichment_evidence->>'version' = 'd10_example_evidence_v1'
          AND e.enrichment_evidence->>'status' = 'source_extracted' THEN 1
        WHEN e.expression_id IS NOT NULL AND e.source = 'ai_fallback'
          AND e.enrichment_evidence->>'expression_review_version' = 'd10_expression_review_v2'
          AND e.enrichment_evidence->'review'->>'status' = 'accepted' THEN 2
        WHEN coalesce(e.source, '') <> 'ai_fallback' THEN 3
        ELSE 4
      END AS grp
    FROM public.entity_examples e
    LEFT JOIN public.expression_catalog mapped ON mapped.id = e.expression_id
    WHERE e.language_code = 'nb' AND e.example_text ~ '[[:alpha:]]' AND e.example_text !~* '^[[:space:]]*(https?://|<)'
      AND e.expression_id IN (SELECT id FROM requested_expressions)
  ), one_per_sentence AS (
    SELECT r.*, row_number() OVER (PARTITION BY r.expression_id, r.norm ORDER BY r.grp, r.updated_at DESC NULLS LAST, r.id) AS sentence_rank,
      bool_or(r.grp < 9) OVER (PARTITION BY r.expression_id) AS owner_has_translated
    FROM ex_rows r
  ), ex_top AS (
    SELECT s.*, row_number() OVER (PARTITION BY s.expression_id ORDER BY s.grp, s.updated_at DESC NULLS LAST, s.id) AS rank
    FROM one_per_sentence s WHERE s.sentence_rank = 1 AND (s.grp < 9 OR NOT s.owner_has_translated)
  )
  SELECT t.lexeme_id, t.expression_id, t.id, t.example_text, t.translation_uk, t.source, NULL::text, t.enrichment_evidence
  FROM lex_top t WHERE t.rk <= 3
  UNION ALL
  SELECT x.resolved_lexeme_id, x.expression_id, x.id, x.example_text, x.translation_uk, x.source, x.cefr_level, x.enrichment_evidence
  FROM ex_top x WHERE x.rank <= 3
$function$;

-- effect: what changes on the cards (NOTICE + the table below; nothing is blocked - the change is intended)
CREATE TEMP TABLE c1127_new ON COMMIT DROP AS SELECT * FROM private.d10_canonical_examples_v2('{}'::uuid[]) WHERE false;
CREATE TEMP TABLE c1127_cls ON COMMIT DROP AS SELECT lexeme_id, id, sense_class FROM private.d10_card_example_candidates_v1('{}'::uuid[]) WHERE false;
DO $new$
DECLARE v_all uuid[]; v_ids uuid[];
BEGIN
  SELECT coalesce(array_agg(id), '{}') INTO v_all FROM c1127_ids;
  FOR i IN 0 .. (coalesce(cardinality(v_all), 0) - 1) / 200 LOOP
    v_ids := v_all[i * 200 + 1 : i * 200 + 200];
    INSERT INTO c1127_new SELECT * FROM private.d10_canonical_examples_v2(v_ids);
    INSERT INTO c1127_cls SELECT c.lexeme_id, c.id, c.sense_class FROM private.d10_card_example_candidates_v1(v_ids) c;
  END LOOP;
END
$new$;
CREATE TEMP TABLE c1127_effect ON COMMIT DROP AS
  WITH j AS (
    SELECT i.id card, o.id old_id, o.translation_uk old_uk, o.source old_src, n.id new_id, n.translation_uk new_uk, n.source new_src,
      (SELECT c.sense_class FROM c1127_cls c WHERE c.lexeme_id = i.id AND c.id = o.id) old_class
    FROM c1127_ids i LEFT JOIN c1127_old o ON o.lexeme_id = i.id LEFT JOIN c1127_new n ON n.lexeme_id = i.id)
  SELECT CASE
      WHEN old_id IS NULL AND new_id IS NULL THEN '0 none before and after'
      WHEN old_id = new_id THEN '1 same example'
      WHEN old_id IS NULL THEN '2 gets an example'
      WHEN new_id IS NULL THEN '3 example hidden until checked / made: old was ' || coalesce(old_class, '?') || ' ' || coalesce(old_src, '')
      ELSE '4 another example: old was ' || coalesce(old_class, '?') || ' ' || coalesce(old_src, '') || ' -> new ' || coalesce(new_src, '')
        || CASE WHEN coalesce(new_uk, '') ~ '[[:alpha:]]' THEN ' (translated)' ELSE ' (Norwegian original)' END
    END AS effect,
    count(*) AS cards,
    (array_agg(l.lemma || '/' || coalesce(l.pos, '-') ORDER BY l.lemma))[1:8] AS sample
  FROM j JOIN public.lexemes l ON l.id = j.card
  GROUP BY 1;
DO $n$ DECLARE r record; BEGIN
  FOR r IN SELECT * FROM c1127_effect ORDER BY effect LOOP RAISE NOTICE 'C-1127: % - % cards (%)', r.effect, r.cards, array_to_string(r.sample, ', '); END LOOP;
END $n$;
SELECT effect, cards, sample FROM c1127_effect
UNION ALL SELECT 'base: cards with examples / of them with a translated non-AI example without address (sample 200 + 100)',
  all_cards, ARRAY[risky_cards::text] FROM c1127_size
ORDER BY effect;

COMMIT;
