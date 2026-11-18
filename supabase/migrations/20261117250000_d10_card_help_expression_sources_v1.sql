-- 20261117250000_d10_card_help_expression_sources_v1.sql
-- C-1117-32 (agreed 18.11.2026): the card help shows the source of an expression only when its catalog type is
-- 'ordbokene_sub_article' or 'naob_expression'; expressions that came into the catalog another way (Lexin, the text
-- analysis: type particle_verb / none - å sette opp, lyse opp, lyse ut) showed no source although Ordbøkene / NAOB
-- confirmed them (the rating says so). Now also 'expression_sources': every source that confirmed the expression, as
-- the server rating counts them (public.verification_stars_v1 sources: article / record / learner_entry / entry).
-- 'expression_source' is unchanged (older app versions). Everything else of the function unchanged.
-- Guard: stops if the live body is not the one of 20261108122500 (whitespace ignored).
BEGIN;

DO $guard$
DECLARE v_key text;
BEGIN
  SELECT md5(regexp_replace(p.prosrc, '\s+', '', 'g')) INTO v_key FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'get_card_help_context_v1';
  IF v_key IS DISTINCT FROM '725ac3f78cf3877e4a9e5b497e717063' THEN
    RAISE EXCEPTION 'BASE_CHANGED: get_card_help_context_v1 key %', v_key;
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.get_card_help_context_v1(p_lexeme_id uuid)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
WITH card AS (
  SELECT id FROM public.lexemes WHERE id = p_lexeme_id
  UNION
  SELECT l.id
  FROM public.expression_catalog x
  JOIN public.lexemes l ON l.id = x.lexeme_id
  WHERE x.id = p_lexeme_id
),
job_hits AS (
  SELECT i.job_id
  FROM public.lexeme_processing_items i
  WHERE i.lexeme_id IN (SELECT id FROM card)
  UNION
  SELECT i.job_id
  FROM public.expression_catalog x
  JOIN public.lexeme_processing_items i ON i.expression_id = x.id
  WHERE x.lexeme_id IN (SELECT id FROM card)
)
SELECT jsonb_build_object(
  'analysis', (
    SELECT jsonb_build_object('started_at', j.created_at, 'finished_at', j.finished_at,
      'status', j.status, 'kind', j.input_type)
    FROM job_hits h
    JOIN public.lexeme_processing_jobs j ON j.id = h.job_id
    ORDER BY j.created_at DESC LIMIT 1
  ),
  'expression_source', (
    SELECT CASE x.expression_subtype
      WHEN 'naob_expression' THEN 'NAOB'
      WHEN 'ordbokene_sub_article' THEN 'Ordbøkene'
    END
    FROM public.expression_catalog x
    WHERE x.lexeme_id IN (SELECT id FROM card)
      AND x.expression_subtype IN ('naob_expression', 'ordbokene_sub_article')
    ORDER BY CASE WHEN x.id = p_lexeme_id THEN 0 ELSE 1 END, x.id
    LIMIT 1
  ),
  -- C-1117-32 (agreed 18.11.2026): every source that confirmed the expression, as the server rating counts them
  -- (verification_stars_v1: article / record / learner entry / entry), not only the catalog type above
  'expression_sources', (
    SELECT coalesce(jsonb_agg(src.name ORDER BY src.ord), '[]'::jsonb)
    FROM (
      SELECT x.id FROM public.expression_catalog x
      WHERE x.id = p_lexeme_id OR x.lexeme_id IN (SELECT id FROM card)
      ORDER BY CASE WHEN x.id = p_lexeme_id THEN 0 ELSE 1 END, x.id
      LIMIT 1
    ) ex
    JOIN public.verification_stars_v1 s ON s.entity_id = ex.id
    CROSS JOIN LATERAL (VALUES
      (1, 'ordbokene', 'Ordbøkene'), (2, 'naob', 'NAOB'), (3, 'lexin', 'Lexin'),
      (4, 'wiktionary', 'Wiktionary'), (5, 'sprakradet', 'Språkrådet')) AS src(ord, key, name)
    WHERE s.rating -> 'sources' ->> src.key IN ('article', 'record', 'learner_entry', 'entry')
  ),
  'alternatives', '[]'::jsonb
)
WHERE EXISTS (SELECT 1 FROM card);
$function$;

COMMIT;
