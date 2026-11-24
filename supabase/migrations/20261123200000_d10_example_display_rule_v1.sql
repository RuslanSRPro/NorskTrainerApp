-- C-1123-14: which example a card shows (get_lexeme360_examples_v1). Read rule only, no data is changed.
-- 1) The same sentence is shown once: the best row of the group wins.
-- 2) Only examples WITH a Ukrainian translation are shown. An example without a translation is a failed
--    translation: it is shown only as a fallback when the card/expression has no translated example at all.
-- 3) Order (lower = better), then the newest row first (updated_at), then id:
--    expression rows: 1 Lexin with proof of binding (d10_example_evidence_v1 / source_extracted)
--                     2 AI example accepted by the expression review (d10_expression_review_v2)
--                     3 other source examples (Lexin, Ordbokene, ...) with translation
--                     4 other AI examples with translation
--    card rows:       1 Lexin, 3 other sources, 4 AI
--    9 = no translation (fallback only)
-- Signature, returned columns and the top-3 limit per (card, expression) are unchanged.
CREATE OR REPLACE FUNCTION public.get_lexeme360_examples_v1(p_lexeme_ids uuid[] DEFAULT '{}'::uuid[], p_expression_ids uuid[] DEFAULT '{}'::uuid[])
 RETURNS TABLE(lexeme_id uuid, expression_id uuid, id uuid, example_text text, translation_uk text, source text, cefr_level text, enrichment_evidence jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH requested_lexemes AS (
    SELECT DISTINCT id FROM unnest(coalesce(p_lexeme_ids,'{}'::uuid[])) id
  ), requested_expressions AS (
    SELECT DISTINCT id FROM unnest(coalesce(p_expression_ids,'{}'::uuid[])) id
  ), ex_rows AS (
    SELECT coalesce(e.lexeme_id, mapped.lexeme_id) AS resolved_lexeme_id,
      e.expression_id,e.id,e.example_text,e.translation_uk,e.source,NULL::text AS cefr_level,e.enrichment_evidence,
      e.updated_at,
      lower(btrim(regexp_replace(e.example_text,'[[:space:]]+',' ','g'))) AS norm,
      CASE
        WHEN coalesce(e.translation_uk,'') !~ '[[:alpha:]]' THEN 9
        WHEN e.expression_id IS NOT NULL AND e.source='lexin'
          AND e.enrichment_evidence->>'version'='d10_example_evidence_v1'
          AND e.enrichment_evidence->>'status'='source_extracted' THEN 1
        WHEN e.expression_id IS NOT NULL AND e.source='ai_fallback'
          AND e.enrichment_evidence->>'expression_review_version'='d10_expression_review_v2'
          AND e.enrichment_evidence->'review'->>'status'='accepted' THEN 2
        WHEN e.expression_id IS NULL AND e.source='lexin' THEN 1
        WHEN coalesce(e.source,'')<>'ai_fallback' THEN 3
        ELSE 4
      END AS grp
    FROM public.entity_examples e
    LEFT JOIN public.expression_catalog mapped ON mapped.id=e.expression_id
    WHERE e.language_code='nb' AND e.example_text ~ '[[:alpha:]]'
      AND e.example_text !~* '^[[:space:]]*(https?://|<)'
      AND (coalesce(e.lexeme_id,mapped.lexeme_id) IN (SELECT id FROM requested_lexemes)
        OR e.expression_id IN (SELECT id FROM requested_expressions))
  ), one_per_sentence AS (
    SELECT r.*,
      row_number() OVER (PARTITION BY r.resolved_lexeme_id,r.expression_id,r.norm
        ORDER BY r.grp,r.updated_at DESC NULLS LAST,r.id) AS sentence_rank,
      bool_or(r.grp<9) OVER (PARTITION BY r.resolved_lexeme_id,r.expression_id) AS owner_has_translated
    FROM ex_rows r
  ), candidates AS (
    SELECT s.*,
      row_number() OVER (PARTITION BY s.resolved_lexeme_id,s.expression_id
        ORDER BY s.grp,s.updated_at DESC NULLS LAST,s.id) AS rank
    FROM one_per_sentence s
    WHERE s.sentence_rank=1 AND (s.grp<9 OR NOT s.owner_has_translated)
  )
  SELECT c.resolved_lexeme_id,c.expression_id,c.id,c.example_text,c.translation_uk,c.source,c.cefr_level,c.enrichment_evidence
  FROM candidates c WHERE c.rank<=3
  ORDER BY coalesce(c.resolved_lexeme_id,c.expression_id),c.grp,c.updated_at DESC NULLS LAST,c.id;
$function$
;
