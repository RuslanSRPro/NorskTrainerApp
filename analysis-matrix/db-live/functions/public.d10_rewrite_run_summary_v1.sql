-- live definition (pg_get_functiondef), overloads: 1

-- args: p_run_id uuid, p_batch integer
CREATE OR REPLACE FUNCTION public.d10_rewrite_run_summary_v1(p_run_id uuid, p_batch integer DEFAULT NULL::integer)
 RETURNS TABLE(outcome text, uk_result text, example_result text, cards bigint, sample text[])
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT CASE WHEN NOT r.item_created THEN '1 no item in the run'
              WHEN NOT r.reached_enrichment THEN '2 item, no enrichment'
              WHEN r.chains_open > 0 THEN '3 enrichment still running'
              WHEN r.refusal IS NOT NULL THEN '4 refused: ' || r.refusal
              ELSE '5 enrichment done' END,
         r.uk_result, r.example_result, count(*), (array_agg(r.lemma || '/' || coalesce(r.pos, '-') || coalesce(' ' || r.homograph_key, '') ORDER BY r.lemma))[1:5]
  FROM public.d10_rewrite_run_report_v1(p_run_id, p_batch) r
  GROUP BY 1, 2, 3 ORDER BY 1, 4 DESC
$function$
