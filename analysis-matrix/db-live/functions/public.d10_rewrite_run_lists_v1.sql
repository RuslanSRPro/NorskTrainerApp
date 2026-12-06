-- live definition (pg_get_functiondef), overloads: 1

-- args: p_run_id uuid, p_batch integer
CREATE OR REPLACE FUNCTION public.d10_rewrite_run_lists_v1(p_run_id uuid, p_batch integer)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT string_agg(lemma, E'\\n' ORDER BY lower(btrim(lemma)))
  FROM (SELECT DISTINCT ON (lower(btrim(lemma))) lemma FROM private.d10_rewrite_run_card_v1
        WHERE run_id = p_run_id AND batch = p_batch ORDER BY lower(btrim(lemma)), lemma) q
$function$
