BEGIN;

-- Latest completed analysis of this card, or accepted review of its displayed translation.
CREATE OR REPLACE FUNCTION public.d10_card_last_analysis_v1(p_card uuid)
RETURNS timestamptz
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $fn$
  WITH jobs AS (
    SELECT i.job_id FROM public.lexeme_processing_items i WHERE i.lexeme_id = p_card
    UNION
    SELECT i.job_id FROM public.expression_catalog x
    JOIN public.lexeme_processing_items i ON i.expression_id = x.id
    WHERE x.lexeme_id = p_card
  ), reviews AS (
    SELECT t.enrichment_evidence #>> '{review,reviewed_at}' AS stamp
    FROM public.d10_card_translation_basis_v1(ARRAY[p_card]) b
    JOIN public.entity_translations t ON t.id = b.translation_id
    WHERE t.source = 'ai_fallback'
      AND t.enrichment_evidence #>> '{review,status}' = 'accepted'
      AND EXISTS (
        SELECT 1
        FROM jsonb_array_elements_text(
          CASE WHEN jsonb_typeof(t.enrichment_evidence #> ARRAY['review','approved_proposal','answer',
            CASE b.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END]) = 'array'
          THEN t.enrichment_evidence #> ARRAY['review','approved_proposal','answer',
            CASE b.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END]
          ELSE '[]'::jsonb END
        ) AS approved(value)
        WHERE btrim(approved.value) = b.value
      )
  )
  SELECT greatest(
    (SELECT max(greatest(j.finished_at,
       CASE WHEN j.summary->'execution_completed' = 'true'::jsonb
              AND fin.stamp ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T'
              AND pg_input_is_valid(fin.stamp, 'timestamptz')
            THEN fin.stamp::timestamptz END))
     FROM jobs h JOIN public.lexeme_processing_jobs j ON j.id = h.job_id
     CROSS JOIN LATERAL (SELECT j.summary->>'supervisor_completed_at' AS stamp) fin
     WHERE j.status = 'completed'),
    (SELECT max(CASE WHEN stamp ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T' AND pg_input_is_valid(stamp, 'timestamptz')
                     THEN stamp::timestamptz END) FROM reviews)
  );
$fn$;

REVOKE ALL ON FUNCTION public.d10_card_last_analysis_v1(uuid) FROM PUBLIC, anon;

DO $patch$
DECLARE
  src text := pg_get_functiondef('public.get_card_help_bundle_v1(uuid[])'::regprocedure);
  anchor text := 'public.get_card_help_context_v1(l.id)';
BEGIN
  IF strpos(src, '''last_analysis_at''') > 0 THEN RETURN; END IF;
  IF array_length(string_to_array(src, anchor), 1) <> 2 THEN
    RAISE EXCEPTION 'Unexpected help bundle definition';
  END IF;
  EXECUTE replace(src, anchor,
    '(coalesce(' || anchor || ', ''{}''::jsonb) || jsonb_build_object(''last_analysis_at'', public.d10_card_last_analysis_v1(l.id)))');
END;
$patch$;

COMMIT;
