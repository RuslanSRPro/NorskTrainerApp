-- 20261127160000_d10_card_example_order_v1 (C-1127 v5, 27.11.2026) - order inside a display group of the card example rule
-- Found (788 / 789, live): bort adverb («геть») showed «kaste bort - викидати, витрачати (даремно)» - all four Lexin
-- rows of the entry are its examples (e_eks), the newest came first; «gå bort herifra! - іди геть звідси!» renders the
-- card's translation. Now, inside the same display group (own translated / checked / own original), the example whose
-- Ukrainian sentence contains the card's translation (its first word, the last two letters free for the form:
-- «книга» / «книгу») comes first; then source, accepted AI, newest as before. Only the order: nothing is hidden or added.
-- The same order for Lexeme360. Rollback: re-run the two functions of 20261127150000.
SET lock_timeout = '5s';
BEGIN;
DO $guard$
BEGIN
  IF position('d10_card_example_candidates_v1' IN pg_get_functiondef('private.d10_canonical_examples_v2(uuid[])'::regprocedure)) = 0
     OR position('C-1127 v5 order' IN pg_get_functiondef('private.d10_canonical_examples_v2(uuid[])'::regprocedure)) > 0 THEN
    RAISE EXCEPTION 'C-1127 v5: private.d10_canonical_examples_v2 is not the 20261127150000 version - nothing changed';
  END IF;
END
$guard$;
CREATE OR REPLACE FUNCTION private.d10_canonical_examples_v2(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $f$
  -- C-1127 v5 order: within a display group the example whose Ukrainian sentence renders the card's translation
  -- comes first (bort «геть»: «gå bort herifra! - іди геть звідси!» before «kaste bort - викидати»)
  SELECT DISTINCT ON (c.lexeme_id) c.lexeme_id, c.id, c.expression_id, c.language_code, c.example_text, c.translation_uk, c.source, c.enrichment_evidence
  FROM private.d10_card_example_candidates_v1(p_lexeme_ids) c
  WHERE c.display_priority IS NOT NULL
  ORDER BY c.lexeme_id, c.display_priority, CASE WHEN c.translated AND c.basis_value IS NOT NULL AND position(
        lower(left(split_part(split_part(btrim(c.basis_value), ',', 1), ' ', 1),
          greatest(3, length(split_part(split_part(btrim(c.basis_value), ',', 1), ' ', 1)) - 2)))
        IN lower(c.translation_uk)) > 0 THEN 0 ELSE 1 END,
    CASE c.source WHEN 'manual_verified' THEN -10 WHEN 'lexin' THEN 0 WHEN 'ai_fallback' THEN 10 ELSE 1 END,
    CASE WHEN c.source = 'ai_fallback' AND c.enrichment_evidence->'review'->>'status' = 'accepted' THEN 0 ELSE 1 END,
    c.updated_at DESC NULLS LAST, c.id
$f$;
REVOKE ALL ON FUNCTION private.d10_canonical_examples_v2(uuid[]) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_lexeme360_examples_v1(p_lexeme_ids uuid[] DEFAULT '{}'::uuid[], p_expression_ids uuid[] DEFAULT '{}'::uuid[])
 RETURNS TABLE(lexeme_id uuid, expression_id uuid, id uuid, example_text text, translation_uk text, source text, cefr_level text, enrichment_evidence jsonb)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $function$
  -- C-1127: card ids by the card example rule (private.d10_card_example_candidates_v1)
  WITH lex AS (
    SELECT c.*, lower(btrim(regexp_replace(c.example_text, '[[:space:]]+', ' ', 'g'))) AS norm,
      CASE c.source WHEN 'manual_verified' THEN -10 WHEN 'lexin' THEN 0 WHEN 'ai_fallback' THEN 10 ELSE 1 END AS src,
      CASE WHEN c.source = 'ai_fallback' AND c.enrichment_evidence->'review'->>'status' = 'accepted' THEN 0 ELSE 1 END AS acc,
      CASE WHEN c.translated AND c.basis_value IS NOT NULL AND position(
        lower(left(split_part(split_part(btrim(c.basis_value), ',', 1), ' ', 1),
          greatest(3, length(split_part(split_part(btrim(c.basis_value), ',', 1), ' ', 1)) - 2)))
        IN lower(c.translation_uk)) > 0 THEN 0 ELSE 1 END AS rnd
    FROM private.d10_card_example_candidates_v1(ARRAY(SELECT DISTINCT u FROM unnest(coalesce(p_lexeme_ids, '{}'::uuid[])) u)) c
    WHERE c.display_priority IS NOT NULL
  ), lex_one AS (
    SELECT l.*, row_number() OVER (PARTITION BY l.lexeme_id, l.norm ORDER BY l.display_priority, l.rnd, l.src, l.acc, l.updated_at DESC NULLS LAST, l.id) AS sr
    FROM lex l
  ), lex_top AS (
    SELECT o.*, row_number() OVER (PARTITION BY o.lexeme_id ORDER BY o.display_priority, o.rnd, o.src, o.acc, o.updated_at DESC NULLS LAST, o.id) AS rk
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

COMMIT;
