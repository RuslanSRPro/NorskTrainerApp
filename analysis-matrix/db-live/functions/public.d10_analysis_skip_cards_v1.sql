-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_ids uuid[], p_expression_ids uuid[]
CREATE OR REPLACE FUNCTION public.d10_analysis_skip_cards_v1(p_lexeme_ids uuid[], p_expression_ids uuid[])
 RETURNS TABLE(kind text, id uuid, skip_since timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
WITH cfg AS (
  SELECT c.skip_since FROM public.analysis_skip_config_v1 c WHERE c.singleton AND c.skip_since IS NOT NULL
),
req AS (
  SELECT DISTINCT 'lexeme'::text AS kind, u.id AS id, u.id AS card
  FROM unnest(coalesce(p_lexeme_ids, '{}'::uuid[])) AS u(id)
  UNION
  SELECT DISTINCT 'expression', e.id, e.lexeme_id
  FROM public.expression_catalog e
  WHERE e.id = ANY (coalesce(p_expression_ids, '{}'::uuid[])) AND e.lexeme_id IS NOT NULL
),
latest AS (
  SELECT r.kind, r.id, r.card, x.job_id, x.item_id, x.item_status, x.job_status, x.job_created
  FROM req r
  CROSS JOIN LATERAL (
    SELECT y.job_id, y.item_id, y.item_status, y.job_status, y.job_created FROM (
      SELECT j.id AS job_id, i.id AS item_id, i.status AS item_status, j.status AS job_status, j.created_at AS job_created
      FROM public.lexeme_processing_items i
      JOIN public.lexeme_processing_jobs j ON j.id = i.job_id
      WHERE i.lexeme_id = r.card AND j.input_type = 'text'
      UNION ALL
      SELECT j.id, i.id, i.status, j.status, j.created_at
      FROM public.expression_catalog ce
      JOIN public.lexeme_processing_items i ON i.expression_id = ce.id
      JOIN public.lexeme_processing_jobs j ON j.id = i.job_id
      WHERE ce.lexeme_id = r.card AND j.input_type = 'text'
    ) y
    ORDER BY y.job_created DESC, y.item_status = 'done' ASC
    LIMIT 1
  ) x
)
SELECT l.kind, l.id, cfg.skip_since
FROM latest l
CROSS JOIN cfg
JOIN public.lexemes card ON card.id = l.card
WHERE l.job_created >= cfg.skip_since
  AND l.job_status = 'completed'
  AND l.item_status = 'done'
  AND coalesce(card.dictionary_status, 'active') <> 'excluded'
  AND NOT EXISTS (SELECT 1 FROM private.d10_deferred_enrichment_v1 d WHERE d.lexeme_id = l.card)
  AND NOT EXISTS (SELECT 1 FROM private.d10_job_enrichment_item_state_v1 s
                  WHERE s.job_id = l.job_id AND s.item_id = l.item_id AND s.status NOT IN ('done', 'no_data'));
$function$
