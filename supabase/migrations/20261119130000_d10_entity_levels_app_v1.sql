-- 20261119130000_d10_entity_levels_app_v1.sql
-- C-1119-07 (agreed 19.11.2026): the app shows the display level of C-1119-05 (private.d10_entity_level_v1).
--   1. private.d10_entity_level_of_v1(id): the level row of a card. The id may be a lexeme (word card), an
--      expression_catalog id (carousel) or the lexeme of an expression (expression_catalog.lexeme_id).
--   2. public.get_entity_levels_v1(ids): read only, {id: {band, zipf, homograph_shared, check_needed}} for the badge
--      at the top of a card (only ids that have a level).
--   3. public.get_card_help_context_v1: new key 'frequency' (Zipf by source, band, adjustments, Kelly) for the card help.
--      Everything else of the function unchanged.
-- Old fields (lexemes.cefr_level / frequency_rank ...) are not touched; the app stops reading them on the card top.
-- Guard: stops if the live body of get_card_help_context_v1 is not the one of 20261117250000 (whitespace ignored).
BEGIN;

DO $guard$
DECLARE v_key text;
BEGIN
  SELECT md5(regexp_replace(p.prosrc, '\s+', '', 'g')) INTO v_key FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'get_card_help_context_v1';
  IF v_key IS DISTINCT FROM '168a64035ba61053824454db870433cc' THEN
    RAISE EXCEPTION 'BASE_CHANGED: get_card_help_context_v1 key %', v_key;
  END IF;
  IF to_regclass('private.d10_entity_level_v1') IS NULL THEN
    RAISE EXCEPTION 'C-1119-05 missing: private.d10_entity_level_v1';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION private.d10_entity_level_of_v1(p_id uuid)
RETURNS private.d10_entity_level_v1
LANGUAGE sql STABLE SET search_path = pg_catalog, public AS $$
  SELECT (r.v).* FROM (
    SELECT v AS v, 1 AS ord FROM private.d10_entity_level_v1 v WHERE v.expression_id = p_id
    UNION ALL
    SELECT v, 2 FROM private.d10_entity_level_v1 v WHERE v.lexeme_id = p_id
    UNION ALL
    SELECT v, 3 FROM public.expression_catalog x
    JOIN private.d10_entity_level_v1 v ON v.expression_id = x.id
    WHERE x.lexeme_id = p_id
  ) r
  ORDER BY r.ord, (r.v).id
  LIMIT 1
$$;

CREATE OR REPLACE FUNCTION public.get_entity_levels_v1(p_ids uuid[])
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT coalesce(jsonb_object_agg(i.id::text, jsonb_build_object('band', v.band, 'zipf', v.zipf,
           'homograph_shared', v.homograph_shared, 'check_needed', v.check_needed)), '{}'::jsonb)
  FROM (SELECT DISTINCT unnest(p_ids[1:500]) AS id) i
  CROSS JOIN LATERAL private.d10_entity_level_of_v1(i.id) v
  WHERE i.id IS NOT NULL AND v.id IS NOT NULL
$$;
REVOKE ALL ON FUNCTION private.d10_entity_level_of_v1(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_entity_levels_v1(uuid[]) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.get_entity_levels_v1(uuid[]) TO authenticated, anon, service_role';
  END IF;
END $$;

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
  -- C-1119-07 (agreed 19.11.2026): frequency and display level (private.d10_entity_level_v1, C-1119-05)
  'frequency', (
    SELECT jsonb_build_object('band', v.band, 'band_frequency', v.band_frequency, 'zipf', v.zipf,
      'zipf_by_source', v.zipf_by_source, 'sources', v.sources, 'check_needed', v.check_needed,
      'adjustments', v.adjustments, 'cefr_kelly', v.cefr_kelly, 'homograph_shared', v.homograph_shared,
      'computed_at', v.computed_at)
    FROM private.d10_entity_level_of_v1(p_lexeme_id) v
    WHERE v.id IS NOT NULL
  ),
  'alternatives', '[]'::jsonb
)
WHERE EXISTS (SELECT 1 FROM card);
$function$;

COMMIT;
