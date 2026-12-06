-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_publish_siblings_all_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE r record; v jsonb; v_glosses integer := 0; v_written integer := 0; v_removed integer := 0;
BEGIN
  IF NOT public.d10_synonym_publication_on_v1() THEN
    RETURN jsonb_build_object('ok', false, 'error', 'PUBLICATION_OFF');
  END IF;
  FOR r IN SELECT DISTINCT coalesce(c.gloss_id, c.bm_gloss_id) AS gloss_id FROM public.synonym_pair_v1 p
           JOIN public.synonym_candidate_queue c ON c.id = p.candidate_id
           WHERE coalesce(c.gloss_id, c.bm_gloss_id) IS NOT NULL AND p.status = 'done'
  LOOP
    v := public.d10_synonym_publish_siblings_v1(r.gloss_id);
    v_glosses := v_glosses + 1;
    v_written := v_written + coalesce((v->>'links_written')::int, 0);
    v_removed := v_removed + coalesce((v->>'links_removed')::int, 0);
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'glosses', v_glosses, 'links_written', v_written, 'links_removed', v_removed);
END
$function$
