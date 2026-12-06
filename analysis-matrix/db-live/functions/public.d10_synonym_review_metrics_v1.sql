-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_review_metrics_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
 WITH latest AS (
  SELECT DISTINCT ON (pair_id,snapshot_hash) * FROM private.synonym_human_reviews_v1 ORDER BY pair_id,snapshot_hash,created_at DESC,id DESC
 ), scored AS (
  SELECT r.expected_decision,p.decision,p.status,
   r.snapshot_hash=p.snapshot_hash AS current_input FROM latest r JOIN public.synonym_pair_v1 p ON p.id=r.pair_id
 )
 SELECT jsonb_build_object('reviewed',count(*),'stale_reviews',count(*) FILTER(WHERE NOT current_input),
  'current_decided',count(*) FILTER(WHERE current_input AND status='done'),
  'true_strict',count(*) FILTER(WHERE current_input AND status='done' AND expected_decision='verified_synonym' AND decision='verified_synonym'),
  'false_strict',count(*) FILTER(WHERE current_input AND status='done' AND expected_decision<>'verified_synonym' AND decision='verified_synonym'),
  'missed_strict',count(*) FILTER(WHERE current_input AND status='done' AND expected_decision='verified_synonym' AND decision<>'verified_synonym'),
  'note','Pair classification only. Candidate discovery recall needs a gold list including pairs never collected.')
 FROM scored
$function$
