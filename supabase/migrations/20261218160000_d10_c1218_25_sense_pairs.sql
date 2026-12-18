-- C-1218-25 · D124-a2 (first part; replaces C-1218-24, which was not applied): the verdict on a pair of senses is symmetric,
-- stays current only under the current rules, and two verdicts on one pair that disagree are judged again.
-- Replaces the functions of 20261218140000 (C-1218-21) with the same signatures; adds private.d10_same_pair_v1. Read only:
-- the screen and the worker do not call these functions yet.
--   * a verdict independent / same holds after the two senses change places (it may be stored on either row);
--   * an earlier verdict on the same pair under other rules sends the pair to a new review (needs_review), even when an old joint
--     approval exists and the words have different stems (отримувати / одержувати): a synonym never opens a position by itself;
--   * current verdicts on both rows that disagree are «contradictory» -> needs_review; no row wins by its place, so the result
--     never depends on the order of reading or on which row a write reached last.
-- As in C-1218-21, nothing existing is changed: the card screen, the worker and every function used today read the same rows
-- as before (checked on Production in a rolled-back block: 2023 rows, all equal). Agreed 18.12.2026 (D124, D130, D131).
--
-- The key of a sense is built from fields already stored; nothing stored is rewritten (the verdicts kept under D127 stay valid):
--   Ordbøkene word sense  «article:definition id» + its dictionary   -> ob:bm:14021:3  (the definition id, not its place)
--   Ordbøkene expression  «ordbokene:article:code»                   -> obx:article:code
--   Lexin word entry      the entry (Lexin splits a polysemous word into entries) -> lx:10352
--   NAOB / Wiktionary     their own stored reference
--   anything else (an article without a sense, a Lexin idiom, an unknown source): no key - the sense is not bound (D119).
CREATE OR REPLACE FUNCTION private.d10_sense_key_v1(p_ref text, p_dictionary text DEFAULT NULL, p_provider text DEFAULT NULL)
 RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO ''
AS $$
  SELECT CASE
    WHEN r IS NULL OR r = '' THEN NULL
    WHEN r ~ '^[0-9]+:[0-9]+$' THEN CASE WHEN d IN ('bm', 'nn') THEN 'ob:' || d || ':' || r END
    WHEN r ~ '^ordbokene:[0-9]+:.+$' THEN 'obx:' || substr(r, 11)
    WHEN r ~ '^lexin:[0-9]+$' THEN 'lx:' || substr(r, 7)
    WHEN r ~ '^[0-9]+$' AND p = 'lexin' THEN 'lx:' || r
    WHEN r ~ '^naob:[^:]+:[0-9]+$' OR r ~ '^wiktionary:[^:]+:[0-9]+$' THEN r
  END
  FROM (SELECT btrim(p_ref) AS r, lower(btrim(p_dictionary)) AS d, lower(btrim(p_provider)) AS p) x
$$;

-- A verdict on a pair stored under the key of a sense is current only for the same rules, card translation and both sentences:
-- a refusal of an earlier version of the pair never blocks a new one, an approval of an earlier version never approves it.
CREATE OR REPLACE FUNCTION private.d10_sense_check_current_v1(p_check jsonb, p_status text, p_value text, p_nb text, p_uk text)
 RETURNS boolean LANGUAGE sql STABLE SET search_path TO ''
AS $$
  SELECT coalesce(p_check ->> 'status' = p_status AND p_check ->> 'rules' = private.d10_content_rules_version_v1()
    AND btrim(p_check ->> 'card_translation') = btrim(p_value) AND btrim(p_check ->> 'example_nb') = btrim(p_nb)
    AND btrim(p_check ->> 'translation_uk') = btrim(p_uk), false)
$$;
-- An accepted AI example made for this sense and this translation of it (p_current: under the current rules only).
CREATE OR REPLACE FUNCTION private.d10_ai_example_for_v1(p_source text, p_evidence jsonb, p_key text, p_value text, p_nb text, p_uk text, p_current boolean)
 RETURNS boolean LANGUAGE sql STABLE SET search_path TO ''
AS $$
  SELECT coalesce(p_source = 'ai_fallback' AND p_evidence #>> '{review,status}' = 'accepted'
    AND (NOT p_current OR p_evidence #>> '{review,rules}' = private.d10_content_rules_version_v1())
    AND private.d10_sense_key_v1(p_evidence #>> '{review,approved_proposal,answer,sense_refs,0}',
          p_evidence #>> '{review,approved_proposal,context,dictionary}', NULL) = p_key
    AND btrim(p_evidence #>> '{review,approved_proposal,answer,translation_ua,0}') = btrim(p_value)
    AND btrim(p_evidence #>> '{review,approved_proposal,answer,example_nb}') = btrim(p_nb)
    AND btrim(p_evidence #>> '{review,approved_proposal,answer,example_translation_ua}') = btrim(p_uk), false)
$$;

-- The stored verdict on a pair names the same two senses (key and word of each) in either order: a pair is symmetric.
CREATE OR REPLACE FUNCTION private.d10_same_pair_v1(p_check jsonb, p_key_a text, p_value_a text, p_key_b text, p_value_b text)
 RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO ''
AS $$
  SELECT coalesce(
    (p_check ->> 'first_key' = p_key_a AND btrim(p_check ->> 'first_value') = btrim(p_value_a) AND p_check ->> 'key' = p_key_b AND btrim(p_check ->> 'value') = btrim(p_value_b))
    OR (p_check ->> 'first_key' = p_key_b AND btrim(p_check ->> 'first_value') = btrim(p_value_b) AND p_check ->> 'key' = p_key_a AND btrim(p_check ->> 'value') = btrim(p_value_a)), false)
$$;

-- Every sense of the card the dictionary and the review confirm, with its state. For the worker: a sense without its own
-- example is listed too (state needs_example), else its example would never be made.
--   states      ready; needs_example; needs_check (an example of the sense exists, its verdict is not current: check it
--               again, do not replace it); needs_review (a further sense not judged together with the current first sense,
--               by text and key); unbound; position 1 also shown_unbound (shown as today, no key)
--   position 1  the translation the card shows today (d10_card_translation_basis_v1) with the example the card shows
--               today (get_lexeme360_examples_v1): the old screen and position 1 always agree.
--   further     another confirmed AI sense: an accepted translation of another rank (the review accepts a second pair only
--               for another standard sense) with its own key and another Ukrainian word (not its aspect partner). The source
--               rule is the one of get_canonical_lexeme_translations_v1: AI senses only while the card has no dictionary
--               translation. Lexin entries are not positions yet (see other_keys).
--   unbound     a confirmed translation whose sense cannot be keyed: kept for D119, never a position of its own.
-- A further sense is ready only with an example of ITS OWN: a verdict on the pair stored under its key
-- (card_sense_checks.<key>, written from D124-a2) or an accepted AI example made for its key and its translation.
-- The example of position 1 is never given to another sense; the English of another sense is never used (null instead).
CREATE OR REPLACE FUNCTION private.d10_card_senses_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, sense_position integer, state text, sense_key text, sense_ref text, source text,
   translation_uk_id uuid, translation_uk text, translation_en_id uuid, translation_en text,
   example_id uuid, example_text text, example_translation_uk text, example_evidence jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $$
  WITH requested AS (SELECT DISTINCT u.id FROM unnest(coalesce(p_lexeme_ids, '{}'::uuid[])) u(id) WHERE u.id IS NOT NULL),
  rows_all AS (
    SELECT r.id AS card, t.*,
      coalesce(nullif(btrim(t.canonical_translation), ''), btrim(t.translation)) AS value,
      coalesce(t.enrichment_evidence->>'sense_ref',
        t.enrichment_evidence #>> ARRAY['review','approved_proposal','answer','sense_refs', (coalesce(t.translation_rank, 1) - 1)::text]) AS ref,
      coalesce(t.enrichment_evidence #>> '{content_binding,dictionary}', t.enrichment_evidence #>> '{review,approved_proposal,context,dictionary}') AS dict
    FROM requested r
    JOIN LATERAL (
      SELECT t1.* FROM public.entity_translations t1 WHERE t1.lexeme_id = r.id AND t1.expression_id IS NULL
      UNION ALL
      SELECT t2.* FROM public.expression_catalog x JOIN public.entity_translations t2 ON t2.expression_id = x.id
      WHERE x.lexeme_id = r.id AND t2.lexeme_id IS NULL
    ) t ON true
    WHERE t.translation_type IN ('primary', 'expression_primary') AND t.language_code IN ('uk', 'en')
      AND nullif(btrim(t.translation), '') IS NOT NULL
  ),
  pin AS (SELECT p.lexeme_id AS card, p.homograph FROM private.d10_card_main_sense_v1 p
    JOIN requested r ON r.id = p.lexeme_id WHERE p.source = 'lexin' AND p.expression_id IS NULL),
  keyed AS (
    SELECT a.*,
      CASE WHEN a.source = 'lexin' THEN private.d10_sense_key_v1(a.source_entry_id::text, NULL, 'lexin')
           ELSE private.d10_sense_key_v1(a.ref, a.dict, NULL) END AS skey,
      (a.source IS DISTINCT FROM 'ai_fallback') AS dictionary_row,
      CASE WHEN a.source = 'ai_fallback' THEN coalesce(
             a.enrichment_evidence #>> '{review,status}' = 'accepted'
             OR (a.expression_id IS NOT NULL AND a.enrichment_evidence->>'expression_review_version' = 'd10_expression_review_v2'
                 AND a.enrichment_evidence #>> '{review,status}' = 'accepted'), false)
           ELSE true END AS confirmed
    FROM rows_all a
    LEFT JOIN pin ON pin.card = a.card
    -- another Lexin homograph is another word (as get_canonical_lexeme_translations_v1)
    WHERE NOT (a.source = 'lexin' AND a.source_homograph IS NOT NULL AND pin.homograph IS NOT NULL AND a.source_homograph <> pin.homograph)
  ),
  -- the card's source rule: AI senses only while the card has no dictionary translation in Ukrainian
  family AS (SELECT k.card, bool_or(k.dictionary_row) AS has_dictionary FROM keyed k WHERE k.language_code = 'uk' GROUP BY k.card),
  eligible AS (
    SELECT k.* FROM keyed k JOIN family f ON f.card = k.card
    WHERE k.confirmed AND (k.dictionary_row = f.has_dictionary)
  ),
  basis AS (SELECT b.lexeme_id AS card, b.translation_id FROM public.d10_card_translation_basis_v1(ARRAY(SELECT id FROM requested)) b
    WHERE b.language_code = 'uk'),
  first_sense AS (SELECT b.card, k.id, k.skey, k.ref, k.source, k.value FROM basis b JOIN keyed k ON k.id = b.translation_id),
  -- one row per key: the first variant of a sense in the order of its source
  per_key AS (
    SELECT DISTINCT ON (e.card, e.skey) e.card, e.skey, e.ref, e.source, e.id, e.value, e.entry_order, e.translation_rank, e.sense_rank
    FROM eligible e WHERE e.language_code = 'uk' AND e.skey IS NOT NULL
    ORDER BY e.card, e.skey, coalesce(e.sense_rank, 999), coalesce(e.translation_rank, 999), e.id
  ),
  -- A further position is an AI sense only. Lexin gives no confirmed independent sense yet: its entries of one word also
  -- repeat a sense (glemme: two entries, both «забути»), hold another part of speech (lett: an adverb entry) or a fragment of
  -- the explanation instead of a translation (stå: «приймати вертикальне»). Lexin candidates are decided separately (D130).
  -- No sense is removed by the shape of its word: the stem of D114 joins вчити / вчитися (teach / learn). Only the same
  -- Ukrainian word or an aspect pair listed in public.translation_aspect_priority is no +1 (state same_word: the binding
  -- stays for the worker, no visible position); a word of the same stem otherwise stays a position and is judged
  -- (needs_review).
  other_keys AS (
    SELECT p.*,
      (f.card IS NOT NULL AND (lower(btrim(p.value)) = lower(btrim(f.value)) OR EXISTS (SELECT 1 FROM public.translation_aspect_priority a
        WHERE (lower(a.variant) = lower(btrim(p.value)) AND lower(a.preferred_variant) = lower(btrim(f.value)))
           OR (lower(a.variant) = lower(btrim(f.value)) AND lower(a.preferred_variant) = lower(btrim(p.value)))))) AS same_as_first,
      (f.card IS NOT NULL AND private.d10_uk_stem_v1(p.value) IS NOT NULL
        AND private.d10_uk_stem_v1(p.value) = private.d10_uk_stem_v1(f.value)) AS stem_like_first
    FROM per_key p LEFT JOIN first_sense f ON f.card = p.card
    WHERE p.source = 'ai_fallback' AND (f.card IS NULL OR f.skey IS NULL OR p.skey <> f.skey)
  ),
  ranked_words AS (
    SELECT o.*, row_number() OVER (PARTITION BY o.card, lower(btrim(o.value)) ORDER BY coalesce(o.entry_order, 999999),
      coalesce(o.translation_rank, 999), coalesce(o.sense_rank, 999), o.id) AS word_n
    FROM other_keys o
  ),
  same_word AS (SELECT r.* FROM ranked_words r WHERE r.same_as_first OR r.word_n > 1),
  distinct_words AS (SELECT r.* FROM ranked_words r WHERE NOT r.same_as_first AND r.word_n = 1),
  further AS (
    SELECT p.*,
      -- the review judged this pair together with the CURRENT first translation (one approved answer listing both): only then
      -- is it another sense than the first; a new first translation needs a new review of the pair (needs_review)
      -- matched by text AND key in any order of the answer: a first sense with the same text but another key, or without a
      -- key, proves nothing
      EXISTS (SELECT 1 FROM keyed k JOIN first_sense f ON f.card = p.card AND f.skey IS NOT NULL
        CROSS JOIN LATERAL (SELECT k.enrichment_evidence #> '{review,approved_proposal,answer}' AS a) q
        WHERE k.id = p.id AND jsonb_typeof(q.a -> 'translation_ua') = 'array' AND jsonb_typeof(q.a -> 'sense_refs') = 'array'
          AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(q.a -> 'translation_ua') WITH ORDINALITY u(v, i)
                WHERE btrim(u.v) = btrim(f.value) AND private.d10_sense_key_v1(q.a -> 'sense_refs' ->> (u.i - 1)::int, k.dict, NULL) = f.skey)
          AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(q.a -> 'translation_ua') WITH ORDINALITY u(v, i)
                WHERE btrim(u.v) = btrim(p.value) AND private.d10_sense_key_v1(q.a -> 'sense_refs' ->> (u.i - 1)::int, k.dict, NULL) = p.skey)
      ) AS judged_with_first,
      -- the stored verdict of the review on this pair (written by the worker on the row of the sense, D124-a2): current only for
      -- the same rules and the same two senses (key and word of each); it decides over the shape of the words
      -- (C-1218-25) both rows are read and none wins by its place: verdicts that disagree are «contradictory» and the pair is judged
      -- again, so the result never depends on the order of reading or on which row a write reached last
      (SELECT CASE WHEN count(DISTINCT v.status) > 1 THEN 'contradictory' ELSE min(v.status) END
        FROM (SELECT k.enrichment_evidence -> 'sense_pair_check' ->> 'status' AS status FROM keyed k JOIN first_sense f ON f.card = p.card
          WHERE k.id IN (p.id, f.id) AND k.enrichment_evidence -> 'sense_pair_check' ->> 'rules' = private.d10_content_rules_version_v1()
            AND private.d10_same_pair_v1(k.enrichment_evidence -> 'sense_pair_check', f.skey, f.value, p.skey, p.value)) v) AS pair_verdict,
      -- an earlier verdict on this very pair under other rules: it is asked again, the joint approval alone does not open the position
      EXISTS (SELECT 1 FROM keyed k JOIN first_sense f ON f.card = p.card
        WHERE k.id IN (p.id, f.id) AND k.enrichment_evidence -> 'sense_pair_check' ->> 'rules' IS DISTINCT FROM private.d10_content_rules_version_v1()
          AND private.d10_same_pair_v1(k.enrichment_evidence -> 'sense_pair_check', f.skey, f.value, p.skey, p.value)) AS pair_verdict_stale,
      1 + row_number() OVER (PARTITION BY p.card ORDER BY coalesce(p.entry_order, 999999), coalesce(p.translation_rank, 999),
      coalesce(p.sense_rank, 999), p.id) AS pos
    FROM distinct_words p
  ),
  shown_first AS (SELECT x.lexeme_id AS card, x.id, x.example_text, x.translation_uk, x.enrichment_evidence, x.source,
      row_number() OVER (PARTITION BY x.lexeme_id ORDER BY (x.expression_id IS NOT NULL)) AS n
    FROM public.get_lexeme360_examples_v1(ARRAY(SELECT id FROM requested), '{}'::uuid[]) x),
  card_examples AS (
    SELECT r.id AS card, e.* FROM requested r
    JOIN LATERAL (
      SELECT e1.* FROM public.entity_examples e1 WHERE e1.lexeme_id = r.id AND e1.expression_id IS NULL
      UNION ALL
      SELECT e2.* FROM public.expression_catalog x JOIN public.entity_examples e2 ON e2.expression_id = x.id
      WHERE x.lexeme_id = r.id AND e2.lexeme_id IS NULL
    ) e ON true
    WHERE e.language_code = 'nb' AND e.example_text ~ '[[:alpha:]]' AND coalesce(e.translation_uk, '') ~ '[[:alpha:]]'
      AND NOT (coalesce(e.enrichment_evidence, '{}'::jsonb) ? 'old_example_rejection')
  ),
  own_example AS (
    SELECT DISTINCT ON (f.card, f.skey) f.card, f.skey, e.id, e.example_text, e.translation_uk, e.enrichment_evidence
    FROM further f
    JOIN card_examples e ON e.card = f.card
    LEFT JOIN shown_first s ON s.card = f.card AND s.n = 1
    WHERE e.id IS DISTINCT FROM s.id
      -- a refusal of this pair for this sense wins over any earlier approval
      AND NOT private.d10_sense_check_current_v1(e.enrichment_evidence -> 'card_sense_checks' -> f.skey, 'refused', f.value, e.example_text, e.translation_uk)
      AND (
      -- a verdict on THIS pair for THIS sense and its translation, under the current rules (D127 per sense)
      private.d10_sense_check_current_v1(e.enrichment_evidence -> 'card_sense_checks' -> f.skey, 'accepted', f.value, e.example_text, e.translation_uk)
      OR private.d10_ai_example_for_v1(e.source, e.enrichment_evidence, f.skey, f.value, e.example_text, e.translation_uk, true))
    ORDER BY f.card, f.skey, CASE e.source WHEN 'manual_verified' THEN 0 WHEN 'lexin' THEN 1 ELSE 2 END, e.updated_at DESC NULLS LAST, e.id
  ),
  -- an example made or checked for this sense whose verdict is not current (other rules): it is checked again, not replaced
  stale_example AS (
    SELECT DISTINCT ON (f.card, f.skey) f.card, f.skey, e.id, e.example_text, e.translation_uk, e.enrichment_evidence
    FROM further f JOIN card_examples e ON e.card = f.card
    LEFT JOIN shown_first s ON s.card = f.card AND s.n = 1
    WHERE e.id IS DISTINCT FROM s.id
      AND NOT private.d10_sense_check_current_v1(e.enrichment_evidence -> 'card_sense_checks' -> f.skey, 'refused', f.value, e.example_text, e.translation_uk)
      AND (private.d10_ai_example_for_v1(e.source, e.enrichment_evidence, f.skey, f.value, e.example_text, e.translation_uk, false)
        OR (e.enrichment_evidence #>> ARRAY['card_sense_checks', f.skey, 'status'] = 'accepted'
            AND btrim(e.enrichment_evidence #>> ARRAY['card_sense_checks', f.skey, 'card_translation']) = btrim(f.value)))
    ORDER BY f.card, f.skey, e.updated_at DESC NULLS LAST, e.id
  ),
  en_of AS (
    SELECT DISTINCT ON (e.card, e.skey) e.card, e.skey, e.id, e.value FROM eligible e
    WHERE e.language_code = 'en' AND e.skey IS NOT NULL
    ORDER BY e.card, e.skey, coalesce(e.sense_rank, 999), coalesce(e.translation_rank, 999), e.id
  )
  -- position 1 is shown as today; finished only with a key and an example (else the worker still has work to do)
  SELECT f.card, 1, CASE WHEN f.skey IS NULL THEN 'shown_unbound' WHEN s.id IS NULL THEN 'needs_example'
      -- the example shown today counts as finished only with a current verdict (D127); else it is checked again, not replaced
      -- a current refusal of this pair for this sense wins over an approval of any older kind
      WHEN private.d10_sense_check_current_v1(s.enrichment_evidence -> 'card_sense_checks' -> f.skey, 'refused', f.value, s.example_text, s.translation_uk) THEN 'needs_example'
      WHEN s.source = 'manual_verified'
        OR private.d10_lexin_pair_accepted_v1(s.source, s.enrichment_evidence, s.example_text, s.translation_uk, f.value, f.ref)
        OR private.d10_sense_check_current_v1(s.enrichment_evidence -> 'card_sense_checks' -> f.skey, 'accepted', f.value, s.example_text, s.translation_uk)
        OR private.d10_ai_example_for_v1(s.source, s.enrichment_evidence, f.skey, f.value, s.example_text, s.translation_uk, true) THEN 'ready'
      ELSE 'needs_check' END,
    f.skey, f.ref, f.source, f.id, f.value,
    CASE WHEN f.skey IS NOT NULL THEN en.id END, CASE WHEN f.skey IS NOT NULL THEN en.value END,
    s.id, s.example_text, s.translation_uk, s.enrichment_evidence
  FROM first_sense f
  LEFT JOIN en_of en ON en.card = f.card AND en.skey = f.skey
  LEFT JOIN shown_first s ON s.card = f.card AND s.n = 1
  UNION ALL
  SELECT f.card, f.pos::integer, CASE WHEN f.pair_verdict = 'same' THEN 'same_word'
      WHEN f.pair_verdict = 'contradictory' OR (f.pair_verdict IS DISTINCT FROM 'independent' AND (NOT f.judged_with_first OR f.stem_like_first OR f.pair_verdict_stale)) THEN 'needs_review'
      WHEN o.id IS NOT NULL THEN 'ready'
      WHEN st.id IS NOT NULL THEN 'needs_check' ELSE 'needs_example' END, f.skey, f.ref, f.source, f.id, f.value,
    en.id, en.value,
    -- the example of a sense waiting for its review stays in the base and is returned to the worker, never made again
    coalesce(o.id, st.id), coalesce(o.example_text, st.example_text),
    coalesce(o.translation_uk, st.translation_uk), coalesce(o.enrichment_evidence, st.enrichment_evidence)
  FROM further f
  LEFT JOIN en_of en ON en.card = f.card AND en.skey = f.skey
  LEFT JOIN own_example o ON o.card = f.card AND o.skey = f.skey
  LEFT JOIN stale_example st ON st.card = f.card AND st.skey = f.skey
  UNION ALL
  -- the same Ukrainian word as an earlier sense, or its listed aspect partner: no visible position, the binding stays
  SELECT w.card, NULL::integer, 'same_word', w.skey, w.ref, w.source, w.id, w.value, NULL, NULL, NULL, NULL, NULL, NULL
  FROM same_word w
  UNION ALL
  -- a confirmed translation without a key (other than the one shown first): for D119, never a position of its own
  SELECT e.card, NULL::integer, 'unbound', NULL, e.ref, e.source, e.id, e.value, NULL, NULL, NULL, NULL, NULL, NULL
  FROM eligible e LEFT JOIN first_sense f ON f.card = e.card AND f.id = e.id
  WHERE e.language_code = 'uk' AND e.skey IS NULL AND f.id IS NULL
$$;

-- What a card screen may show (D124-c, not used yet): position 1 as today and every further ready sense in its order;
-- of the evidence only the highlights. A later sense moves up only on the
-- screen; its position and key stay.
CREATE OR REPLACE FUNCTION public.get_card_senses_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, sense_position integer, sense_key text, translation_uk text, translation_en text,
   example_id uuid, example_text text, example_translation_uk text, example_highlights jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $$
  SELECT s.lexeme_id, s.sense_position, s.sense_key, s.translation_uk, s.translation_en, s.example_id, s.example_text,
    s.example_translation_uk, s.example_evidence -> 'example_highlights'
  FROM private.d10_card_senses_v1(p_lexeme_ids) s
  WHERE s.sense_position = 1 OR s.state = 'ready'
  ORDER BY s.lexeme_id, s.sense_position
$$;
-- rights (the default privileges of the schema grant every new function to anon): users read the screen function only
-- signed in; the inner functions are the service's
REVOKE ALL ON FUNCTION private.d10_sense_key_v1(text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.d10_card_senses_v1(uuid[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.d10_sense_check_current_v1(jsonb, text, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.d10_same_pair_v1(jsonb, text, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.d10_ai_example_for_v1(text, jsonb, text, text, text, text, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_card_senses_v1(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.d10_sense_key_v1(text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION private.d10_card_senses_v1(uuid[]) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_card_senses_v1(uuid[]) TO authenticated, service_role;
