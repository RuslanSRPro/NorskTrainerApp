-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_publish_all_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  r record;
  v_published integer := 0;
  v_withdrawn integer := 0;
  v_synced integer := 0;
  v_res text;
BEGIN
  IF NOT public.d10_synonym_publication_on_v1() THEN
    RETURN jsonb_build_object('ok', false, 'error', 'PUBLICATION_OFF',
      'hint', 'update public.synonym_verifier_config_v1 set dry_run = false;');
  END IF;
  FOR r IN SELECT DISTINCT p.source_entity_type st, p.source_entity_id si, p.target_entity_type tt, p.target_entity_id ti
           FROM public.synonym_pair_v1 p
           WHERE p.published OR (p.status = 'done' AND p.decision IN ('verified_synonym', 'contextual_synonym'))
  LOOP
    v_res := public.d10_synonym_publish_link_v1(r.st, r.si, r.tt, r.ti);
    IF v_res = 'published' THEN v_published := v_published + 1; ELSIF v_res = 'withdrawn' THEN v_withdrawn := v_withdrawn + 1; END IF;
  END LOOP;
  -- every card that shows synonyms today is synced again (old unverified ones disappear)
  FOR r IN SELECT l.id FROM public.lexemes l WHERE l.synonyms IS NOT NULL
  LOOP
    PERFORM public.sync_lexeme_synonym_column(r.id);
    v_synced := v_synced + 1;
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'links_published', v_published, 'links_withdrawn', v_withdrawn,
    'cards_synced', v_synced);
END
$function$
