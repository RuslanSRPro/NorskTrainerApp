-- 20261125170000_d10_canonical_example_translated_first_v1.sql (C-1123-33)
-- Found 25.11 (727, bry): the card shows "unnskyld at jeg bryr dere" (Lexin, no translation) although a translated
-- example exists ("Bry hjernen med kompliserte saker." / "Напружуй мозок складними справами.").
-- Two functions choose the example of a card: get_lexeme360_examples_v1 (360 sheet) got the rule "translated first"
-- in C-1123-14 (23.11); get_canonical_lexeme_examples_v1 (card in reading, search, training - services/api.ts
-- fetchExampleMap) kept its order: source score (Lexin 0, AI 10) + 2 for no translation -> an untranslated Lexin
-- sentence (2) won over a translated AI one (10).
-- Now the same rule in both: translated first, then the existing sense match (sense_rank, unchanged; another sense is
-- still never shown), source, accepted AI, newest. Signature and columns unchanged; read rule only, no data changed.
SET lock_timeout = '5s';
DO $guard$
BEGIN
  IF position('+CASE WHEN candidate.translation_uk' IN pg_get_functiondef('public.get_canonical_lexeme_examples_v1(uuid[])'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'C-1123-33: get_canonical_lexeme_examples_v1 is not the 22.11 version - nothing changed';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.get_canonical_lexeme_examples_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF p_lexeme_ids IS NULL OR cardinality(p_lexeme_ids)>200 OR array_position(p_lexeme_ids,NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'EXAMPLE_RPC_EXPLICIT_IDS_REQUIRED';
  END IF;
  RETURN QUERY
  WITH shown AS MATERIALIZED (SELECT * FROM public.get_canonical_lexeme_translations_v1(p_lexeme_ids))
  SELECT scoped.id::uuid,e.id::uuid,e.expression_id::uuid,e.language_code::text,e.example_text::text,e.translation_uk::text,e.source::text,e.enrichment_evidence::jsonb
  FROM (SELECT DISTINCT u.id FROM unnest(p_lexeme_ids) AS u(id)) requested
  JOIN public.lexemes scoped ON scoped.id=requested.id
  LEFT JOIN LATERAL (
    SELECT t.source,t.source_entry_id::text AS entry_id,s.language_code,
      coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation)) AS value,
      coalesce(t.enrichment_evidence->>'sense_ref',t.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}') AS sense_ref
    FROM public.entity_translations t JOIN shown s ON s.lexeme_id=scoped.id AND s.language_code=t.language_code
    WHERE ((t.lexeme_id=scoped.id AND t.expression_id IS NULL)
      OR (t.lexeme_id IS NULL AND EXISTS(SELECT 1 FROM public.expression_catalog x WHERE x.id=t.expression_id AND x.lexeme_id=scoped.id)))
      AND t.translation_type IN ('primary','expression_primary')
      AND nullif(btrim(t.translation),'') IS NOT NULL
      AND (s.translation=coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))
        OR left(s.translation,length(coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation)))+2)=coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))||', ')
    ORDER BY CASE s.language_code WHEN 'uk' THEN 0 ELSE 1 END,
      CASE t.source WHEN 'manual_verified' THEN 0 WHEN 'lexin' THEN 1 WHEN 'ai_fallback' THEN 2 ELSE 9 END,
      length(coalesce(nullif(btrim(t.canonical_translation),''),btrim(t.translation))) DESC,t.translation_rank,t.id
    LIMIT 1
  ) basis ON true
  JOIN LATERAL (
    SELECT candidate.*,
      CASE
        WHEN basis.source='lexin' AND basis.entry_id IS NOT NULL AND candidate.source='lexin'
          THEN CASE WHEN candidate.source_entry_id::text=basis.entry_id THEN 0 ELSE 2 END
        WHEN basis.sense_ref IS NOT NULL
          AND coalesce(candidate.enrichment_evidence->>'sense_ref',candidate.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}') IS NOT NULL
          AND (candidate.source<>'ai_fallback' OR candidate.enrichment_evidence->'review'->>'status'='accepted')
          THEN CASE WHEN coalesce(candidate.enrichment_evidence->>'sense_ref',candidate.enrichment_evidence#>>'{review,approved_proposal,answer,sense_refs,0}')=basis.sense_ref THEN 0 ELSE 2 END
        WHEN candidate.source='ai_fallback' AND candidate.enrichment_evidence->'review'->>'status'='accepted'
          AND candidate.enrichment_evidence#>>ARRAY['review','approved_proposal','answer',CASE basis.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END,'0']=basis.value THEN 0
        ELSE 1
      END AS sense_rank
    FROM public.entity_examples candidate
    WHERE ((candidate.lexeme_id=scoped.id AND candidate.expression_id IS NULL)
      OR (candidate.expression_id IS NOT NULL AND candidate.lexeme_id IS NULL AND EXISTS(SELECT 1 FROM public.expression_catalog x WHERE x.id=candidate.expression_id AND x.lexeme_id=scoped.id)))
      AND candidate.language_code='nb' AND candidate.example_text ~ '[[:alpha:]]'
      AND candidate.example_text !~* '^[[:space:]]*(https?://|<)'
    -- C-1123-33: a translated example first (the C-1123-14 rule of get_lexeme360_examples_v1); an example without a
    -- Ukrainian translation only when the card has no translated one. Then sense, source, accepted AI, newest.
    ORDER BY CASE WHEN candidate.translation_uk ~ '[[:alpha:]]' AND candidate.translation_uk !~* '^[[:space:]]*(https?://|<)' THEN 0 ELSE 1 END,
      sense_rank,
      CASE candidate.source WHEN 'manual_verified' THEN -10 WHEN 'lexin' THEN 0 WHEN 'ai_fallback' THEN 10 ELSE 1 END,
      CASE WHEN candidate.source='ai_fallback' AND candidate.enrichment_evidence->'review'->>'status'='accepted' THEN 0 ELSE 1 END,
      candidate.updated_at DESC NULLS LAST,
      candidate.id
    LIMIT 1
  ) e ON e.sense_rank<2
  ORDER BY scoped.id,e.id;
END;
$function$;
