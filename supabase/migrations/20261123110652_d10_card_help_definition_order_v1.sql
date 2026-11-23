-- Preserve existing numeric source-entry definition ordering.
-- Prepared stored evidence read with card data. No verification/source/AI calls.
CREATE OR REPLACE FUNCTION public.get_card_help_bundle_v1(p_ids uuid[])
RETURNS TABLE(lexeme_id uuid, stars integer, rating jsonb, definition_rows jsonb, context jsonb)
LANGUAGE plpgsql STABLE SECURITY INVOKER
SET search_path TO 'pg_catalog', 'public'
AS $fn$
BEGIN
  IF coalesce(cardinality(p_ids),0) > 100 THEN
    RAISE EXCEPTION 'at most 100 card IDs per help batch' USING ERRCODE='22023';
  END IF;
  RETURN QUERY
  SELECT l.id, s.stars::integer, s.rating,
    coalesce((SELECT jsonb_agg(jsonb_build_object('lang',d.language_code,'text',d.text)
      ORDER BY d.kind,d.entry_order NULLS LAST,d.sense_rank NULLS LAST,d.translation_rank NULLS LAST,d.source_entry_id NULLS LAST,d.id)
      FROM (
        SELECT 0 AS kind,e.id,e.language_code,e.definition AS text,
          NULL::integer AS entry_order,NULL::integer AS sense_rank,NULL::integer AS translation_rank,e.source_entry_id
        FROM public.entity_definitions e WHERE e.lexeme_id=l.id AND e.expression_id IS NULL
        UNION ALL
        SELECT 1,t.id,t.language_code,t.translation,t.entry_order::integer,t.sense_rank::integer,t.translation_rank::integer,NULL::integer
        FROM public.entity_translations t
        WHERE t.lexeme_id=l.id AND t.expression_id IS NULL AND t.translation_type='definition'
      ) d), '[]'::jsonb),
    public.get_card_help_context_v1(l.id)
  FROM public.lexemes l
  LEFT JOIN public.verification_stars_v1 s ON s.entity_type='lexeme' AND s.entity_id=l.id
  WHERE l.id=ANY(p_ids);
END;
$fn$;
REVOKE ALL ON FUNCTION public.get_card_help_bundle_v1(uuid[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_card_help_bundle_v1(uuid[]) TO authenticated,service_role;
COMMENT ON FUNCTION public.get_card_help_bundle_v1(uuid[]) IS 'Read stored rating, own definitions and existing help context with a card batch; no source refresh.';
