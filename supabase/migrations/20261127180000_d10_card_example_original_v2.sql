-- 20261127180000_d10_card_example_original_v2 (C-1127 v6, 27.11.2026) - the card example rule shows again a dictionary
-- sentence of unknown sense that has NO Ukrainian sentence, as the last group (after own translated / checked / own
-- original). Found by 790 on the live base after v4: 994 cards with examples showed none - "only untranslated examples
-- of unknown sense", mostly expressions with the examples of their own Ordbokene article ([snu|vri] og vende på, å
-- bekymre seg for); before v4 they showed that Norwegian sentence. Hiding it was not part of the agreed rule (the
-- review hides TRANSLATED pairs of unknown sense - the Ukrainian sentence may be another sense; a Norwegian dictionary
-- sentence alone claims nothing). Unchanged: translated pairs of unknown sense and AI examples stay hidden until
-- checked; the enrichment still counts such a sentence as no example (it makes or checks one).
-- Rollback: re-run private.d10_card_example_candidates_v1 of 20261127150000.
SET lock_timeout = '5s';
BEGIN;
DO $guard$
BEGIN
  -- v2 of this file: v1 required the order migration 20261127160000 too, which this change does not need (it failed
  -- live where 20261127160000 was not applied). Needed: the rule of 20261127150000 (v4), not yet v6.
  IF to_regprocedure('private.d10_card_example_candidates_v1(uuid[])') IS NULL
     OR position('UNION ALL' IN pg_get_functiondef('private.d10_card_example_candidates_v1(uuid[])'::regprocedure)) = 0
     OR position('C-1127 v6' IN pg_get_functiondef('private.d10_card_example_candidates_v1(uuid[])'::regprocedure)) > 0 THEN
    RAISE EXCEPTION 'C-1127 v6: private.d10_card_example_candidates_v1 is not the 20261127150000 version - nothing changed';
  END IF;
END
$guard$;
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
         WHEN c.sense_class = 'own' THEN 2
         -- C-1127 v6: a dictionary sentence of unknown sense WITHOUT a Ukrainian sentence is shown last (it claims no
         -- translation; 790: 994 cards - mostly expressions with the examples of their own Ordbokene article - had
         -- lost their only example with v4). A translated pair of unknown sense and an AI example stay hidden until checked.
         WHEN c.sense_class = 'unknown' AND NOT c.translated AND c.source <> 'ai_fallback' THEN 3 END,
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
    FROM (
      -- the card's own examples and those of its catalog entries, as two indexed branches (C-1127 speed)
      SELECT e1.* FROM public.entity_examples e1 WHERE e1.lexeme_id = scoped.id AND e1.expression_id IS NULL
      UNION ALL
      SELECT e2.* FROM public.expression_catalog x JOIN public.entity_examples e2 ON e2.expression_id = x.id
      WHERE x.lexeme_id = scoped.id AND e2.lexeme_id IS NULL
    ) e
    CROSS JOIN LATERAL (SELECT coalesce(e.enrichment_evidence->>'sense_ref',
      e.enrichment_evidence #>> '{review,approved_proposal,answer,sense_refs,0}') AS ref) r
    WHERE e.language_code = 'nb' AND e.example_text ~ '[[:alpha:]]'
      AND e.example_text !~* '^[[:space:]]*(https?://|<)'
  ) c ON true
$f$;
REVOKE ALL ON FUNCTION private.d10_card_example_candidates_v1(uuid[]) FROM PUBLIC, anon, authenticated;
COMMIT;
