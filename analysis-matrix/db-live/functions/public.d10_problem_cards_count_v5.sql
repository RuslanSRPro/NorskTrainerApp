-- live definition (pg_get_functiondef), overloads: 1

-- args: p_group text
CREATE OR REPLACE FUNCTION public.d10_problem_cards_count_v5(p_group text DEFAULT 'main'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
 SELECT jsonb_build_object('total', count(*)::integer,
   'final', CASE WHEN p_group = 'sentences' THEN 0 ELSE count(*) FILTER (WHERE private.d10_problem_card_is_final_v1(c))::integer END)
 FROM private.d10_problem_cards_cache_v1 c
 WHERE CASE WHEN p_group = 'sentences'
            THEN c.untranslated_sentences AND NOT (private.d10_problem_card_is_old_v1(c) OR c.no_translated_example)
            ELSE private.d10_problem_card_is_old_v1(c) OR c.no_translated_example END
$function$
